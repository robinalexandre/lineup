/** One watch: its best price and its history, the offers grouped across sites, where it looks and when it tells. */

import type { ReactNode } from 'react';
import type { PricePoint, WatchDetail, WatchGroup, WatchOffer } from '../../api/watches';
import { Banner } from '../../design/components';
import { Icon, type IconName } from '../../design/Icon';
import { Menu } from '../../design/Menu';
import { PendingButton } from '../../design/PendingButton';
import { agoAge, clock, parseInstant, relativeDay, shortDate } from '../../shared/format';
import { locale } from '../../shared/i18n';
import { watchesCopy as copy } from './copy';
import { Sparkline } from './Sparkline';
import { changeText, everyLabel, kindLabel, money, radiusMetres, radiusText, siteLabel, statusLine } from './watchesModel';

export function WatchDetailPane({
  watch,
  now,
  busy,
  callsPerMonth,
  onEdit,
  onPause,
  onDelete,
  onHide,
  onSitesVisited,
}: {
  watch: WatchDetail;
  now: Date;
  busy: boolean;
  callsPerMonth: number | null;
  onEdit: () => void;
  onPause: (paused: boolean) => void;
  onDelete: () => void;
  /** Hides a listing, or shows it again; absent where the server can't (no `watches_hide`). */
  onHide?: (offer: WatchOffer, hidden: boolean) => void;
  /** Opens Sites visited; absent where the server lists none (no `watches_visited`). */
  onSitesVisited?: () => void;
}) {
  const hidden = watch.hidden ?? [];
  const currency = watch.best?.currency ?? watch.criteria.currency;
  const change = changeText(watch.change, currency);
  const status = statusLine(watch.status);
  const why = copy.statusWhy[watch.status];
  const last = parseInstant(watch.last_run);
  const next = parseInstant(watch.next_run);
  const c = watch.criteria;
  const radius = radiusMetres(c);
  const a = watch.alerts;

  return (
    <article className="watch-detail" aria-labelledby="watch-title">
      <header className="watch-detail__header">
        <p className="watch-detail__state">
          <span className="chip">{kindLabel(watch.kind)}</span>
          {status ? <span className={`chip watch-status--${watch.status}`}>{status}</span> : null}
        </p>
        <h2 className="watch-detail__title" id="watch-title">
          {watch.name}
        </h2>
        {watch.name !== watch.query ? <p className="t-subheadline t-secondary">{watch.query}</p> : null}
        <div className="watch-detail__best">
          <div>
            <p className="watch-detail__price">{watch.best ? money(watch.best.price, watch.best.currency) : copy.noPrice}</p>
            <p className="t-footnote t-secondary">
              {watch.best ? copy.bestOn(watch.best.site) : null}
              {change ? (
                <span className={`tone-text--${change.tone}`}>
                  {watch.best ? ' · ' : null}
                  {change.text}
                </span>
              ) : null}
            </p>
          </div>
          {watch.history.length > 0 ? (
            <Sparkline points={watch.history} label={historyLabel(watch.history, currency, now, true)} width={160} height={40} className="watch-detail__spark" />
          ) : null}
        </div>
        <p className="t-footnote t-secondary">
          {[last ? copy.lastRun(agoAge(last, now)) : null, next && !watch.paused ? copy.nextRun(`${relativeDay(next, now)} ${clock(next)}`) : null]
            .filter(Boolean)
            .join(' · ')}
        </p>
        <div className="watch-detail__actions">
          <button type="button" className="button" onClick={onEdit} disabled={busy}>
            <Icon name="pencil" size={14} />
            {copy.action.edit}
          </button>
          <button type="button" className="button" onClick={() => onPause(!watch.paused)} disabled={busy}>
            <Icon name={watch.paused ? 'play' : 'pause'} size={14} />
            {watch.paused ? copy.action.resume : copy.action.pause}
          </button>
          <PendingButton className="watch-detail__destructive" onClick={onDelete} pending={busy} expecting="seconds">
            <Icon name="trash" size={14} />
            {copy.action.delete}
          </PendingButton>
          {onSitesVisited ? <Menu label={copy.action.more} items={[{ label: copy.action.sitesVisited, icon: 'list', onSelect: onSitesVisited }]} /> : null}
        </div>
      </header>

      {why ? (
        <Banner tone="amber" icon="warning">
          {why}
        </Banner>
      ) : null}

      <section className="facts" aria-label={copy.detail.offers}>
        <h3 className="facts__title t-section-header">{copy.detail.offers}</h3>
        {watch.groups.length === 0 ? (
          <p className="facts__card watch-empty t-secondary">{copy.detail.noOffers}</p>
        ) : (
          <ul className="watch-groups">
            {watch.groups.map((group) => (
              <GroupCard key={group.id} group={group} now={now} onHide={onHide} />
            ))}
          </ul>
        )}
        <p className="facts__footer t-footnote t-secondary">{copy.detail.offersFooter}</p>
      </section>

      <Facts title={copy.detail.sites} footer={copy.detail.sitesFooter}>
        {watch.sites.map((site) => (
          <li key={site.source} className="fact" data-testid={`site-${site.source}`}>
            <span className="fact__label">
              <Icon name={site.source === 'any' ? 'search' : 'tag'} size={14} />
              <span className="watch-site__name">{siteLabel(site.source, site.label)}</span>
              {copy.how[site.how] ? <span className="t-footnote t-secondary">{copy.how[site.how]}</span> : null}
            </span>
            <span className={`fact__value watch-site--${site.status}`}>{copy.siteStatus[site.status] ?? site.status}</span>
          </li>
        ))}
      </Facts>

      <Facts title={copy.detail.looksFor}>
        <Fact icon="search" label={copy.detail.query} value={watch.query} />
        {c.max_price !== null ? <Fact icon="tag" label={copy.detail.maxPrice} value={money(c.max_price, c.currency)} /> : null}
        {c.place ? (
          <Fact icon="pin" label={copy.detail.place} value={radius ? copy.detail.placeRadius(c.place, radiusText(radius)) : c.place} />
        ) : null}
        {c.date_from || c.date_to ? (
          <Fact icon="calendar" label={copy.detail.dates} value={copy.detail.datesValue(day(c.date_from, now), day(c.date_to, now))} />
        ) : null}
        {c.condition && c.condition !== 'any' ? (
          <Fact icon="info" label={copy.detail.condition} value={copy.conditions[c.condition] ?? c.condition} />
        ) : null}
        <Fact icon="repeat" label={copy.detail.frequency} value={everyLabel(watch.every, watch.at)} />
      </Facts>

      <Facts title={copy.detail.alerts} footer={copy.detail.readOnly}>
        <Fact icon="bell" label={copy.detail.alertNew} value={a.new ? copy.detail.on : copy.detail.off} />
        {a.drop_percent !== null ? (
          <Fact icon="arrowDown" label={copy.detail.alertDrop(percentText(a.drop_percent))} value={copy.detail.on} />
        ) : null}
        {a.below !== null ? <Fact icon="arrowDown" label={copy.detail.alertBelow(money(a.below, currency))} value={copy.detail.on} /> : null}
        <Fact icon="restore" label={copy.detail.alertStock} value={a.back_in_stock ? copy.detail.on : copy.detail.off} />
      </Facts>

      <Facts title={copy.detail.spent}>
        <li className="fact">
          <span className="fact__label">
            <Icon name="report" size={14} />
            {watch.spent.month}
          </span>
          <span className="fact__value">
            {callsPerMonth !== null ? copy.detail.spentOf(watch.spent.calls, callsPerMonth) : copy.detail.spentValue(watch.spent.calls)}
          </span>
        </li>
      </Facts>

      {onHide && hidden.length > 0 ? (
        <details className="facts watch-hidden" data-testid="hidden-listings">
          <summary className="facts__title t-section-header watch-hidden__summary">{copy.detail.hidden(hidden.length)}</summary>
          <ul className="watch-offers facts__card">
            {hidden.map((offer) => (
              <OfferRow key={offer.id} offer={offer} now={now} onHide={onHide} hidden />
            ))}
          </ul>
          <p className="facts__footer t-footnote t-secondary">{copy.detail.hiddenFooter}</p>
        </details>
      ) : null}
    </article>
  );
}

type OnHide = ((offer: WatchOffer, hidden: boolean) => void) | undefined;

function GroupCard({ group, now, onHide }: { group: WatchGroup; now: Date; onHide: OnHide }) {
  const [first, ...rest] = group.offers;
  return (
    <li className="watch-group" data-testid={`group-${group.id}`}>
      {rest.length > 0 && first ? (
        <>
          <div className="watch-group__head">
            <p className="t-headline watch-group__title">{group.title}</p>
            <p className="watch-group__price">{money(group.best.price, group.best.currency)}</p>
          </div>
          <p className="t-footnote t-secondary">{`${first.site} ${copy.offer.alsoOn(rest.length)}`}</p>
        </>
      ) : null}
      <ul className="watch-offers">
        {group.offers.map((offer) => (
          <OfferRow key={offer.id} offer={offer} now={now} onHide={onHide} />
        ))}
      </ul>
    </li>
  );
}

function OfferRow({ offer, now, onHide, hidden = false }: { offer: WatchOffer; now: Date; onHide: OnHide; hidden?: boolean }) {
  // A flagged listing's words are not repeated in the button's name.
  const named = offer.flagged ? copy.offer.flaggedTag : offer.title;
  const away = typeof offer.distance_km === 'number' ? copy.offer.distance(new Intl.NumberFormat(locale(), { maximumFractionDigits: 1 }).format(offer.distance_km)) : '';
  const facts = [
    offer.site,
    offer.place,
    away,
    offer.condition === 'used' ? copy.offer.used : offer.condition === 'new' ? copy.offer.newItem : '',
  ]
    .filter(Boolean)
    .join(' · ');
  return (
    <li className={`watch-offer${offer.flagged ? ' watch-offer--flagged' : ''}`} data-testid={`offer-${offer.id}`}>
      <div className="watch-offer__text">
        <p className="watch-offer__title">
          {offer.title}
          {offer.new ? <span className="capsule watch-offer__tag">{copy.offer.newTag}</span> : null}
          {offer.available === false ? <span className="capsule watch-offer__tag">{copy.offer.soldOut}</span> : null}
          {offer.place_unknown === true ? <span className="capsule watch-offer__tag">{copy.offer.placeUnknown}</span> : null}
          {offer.flagged ? (
            <span className="capsule watch-offer__tag watch-offer__flag">
              <Icon name="warning" size={11} />
              {copy.offer.flaggedTag}
            </span>
          ) : null}
        </p>
        <p className="t-footnote t-secondary">{facts}</p>
        {offer.flagged ? <p className="t-footnote watch-offer__why">{copy.offer.flaggedWhy}</p> : null}
      </div>
      <div className="watch-offer__end">
        <span className="watch-offer__price">{money(offer.price, offer.currency)}</span>
        {offer.history.length > 1 ? (
          <Sparkline points={offer.history} label={historyLabel(offer.history, offer.currency, now, false)} width={64} height={18} />
        ) : null}
        {/^https?:\/\//i.test(offer.url) ? (
          <a className="button button--plain watch-offer__open" href={offer.url} target="_blank" rel="noopener noreferrer" aria-label={copy.offer.openOn(offer.site)}>
            {copy.offer.open}
            <Icon name="chevronRight" size={12} />
          </a>
        ) : null}
        {onHide ? (
          <button
            type="button"
            className="button button--plain watch-offer__hide"
            aria-label={hidden ? copy.offer.showLabel(named) : copy.offer.hideLabel(named)}
            onClick={() => onHide(offer, !hidden)}
          >
            {hidden ? copy.offer.show : copy.offer.hide}
          </button>
        ) : null}
      </div>
    </li>
  );
}

function historyLabel(points: PricePoint[], currency: string, now: Date, best: boolean): string {
  const priced = points.filter((p) => typeof p.price === 'number');
  const first = priced[0];
  const last = priced[priced.length - 1];
  if (!first || !last) return '';
  const at = parseInstant(first.at);
  const from = `${money(first.price, currency)}${at ? ` (${shortDate(at, now)})` : ''}`;
  const to = money(last.price, currency);
  return best ? copy.detail.historyLabel(from, to) : copy.detail.offerHistory(from, to);
}

function day(value: string, now: Date): string {
  if (!value) return '…';
  const parsed = parseInstant(`${value}T12:00:00`);
  return parsed ? shortDate(parsed, now) : value;
}

function percentText(value: number): string {
  return new Intl.NumberFormat(locale(), { style: 'percent', maximumFractionDigits: 1 }).format(value / 100);
}

function Facts({ title, children, footer }: { title: string; children: ReactNode; footer?: string }) {
  return (
    <section className="facts" aria-label={title}>
      <h3 className="facts__title t-section-header">{title}</h3>
      <ul className="facts__card">{children}</ul>
      {footer ? <p className="facts__footer t-footnote t-secondary">{footer}</p> : null}
    </section>
  );
}

function Fact({ icon, label, value }: { icon: IconName; label: string; value: string }) {
  return (
    <li className="fact">
      <span className="fact__label">
        <Icon name={icon} size={14} />
        {label}
      </span>
      <span className="fact__value">{value}</span>
    </li>
  );
}
