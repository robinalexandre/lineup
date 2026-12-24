/**
 * « Filtres » (DESIGN §7.12.10): Type chips with their counts, the 20 most used topics, the
 * two-level Dossier list, the links shown, the colour, only the fiches with a picture or a
 * video (when there are some), the expired fiches, and
 * « Réinitialiser ». Changes apply live and are remembered on this browser. The space is the
 * toolbar's scope picker, as on the Mac.
 */

import { COLOR_MODES, type ColorMode, type LinkMode } from './colors';
import { knowledgeCopy } from './copy';
import { useSavoir } from './context';
import { activeFilterCount, CATEGORIES, categoryWord, folderWord, hasMedia, toggled } from './model';
import { Segmented, TypeGlyph } from './parts';

export function FiltersPanel() {
  const { graph, filter, setFilter, display, update } = useSavoir();
  const copy = knowledgeCopy.filter;
  const categoryCounts = graph.categoryCounts(filter.scope, filter.showExpired);
  const topics = graph.topTopics(20);
  const folders = graph.folderCounts();
  const active = activeFilterCount(filter);
  const withMedia = graph.nodes.filter(hasMedia).length;

  return (
    <details className="kpanel__section kfilters" open={active > 0 ? true : undefined}>
      <summary className="kfilters__summary">
        <span className="t-section-header">{copy.title}</span>
        {active > 0 ? (
          <span className="kfilters__badge" aria-label={copy.active(active)}>
            {active}
          </span>
        ) : null}
      </summary>

      <fieldset className="kfilters__group">
        <legend className="kfilters__legend">{copy.type}</legend>
        <div className="kchips">
          {CATEGORIES.filter((c) => (categoryCounts.get(c) ?? 0) > 0 || filter.categories.includes(c)).map((category) => (
            <button
              key={category}
              type="button"
              className={`kchip${filter.categories.includes(category) ? ' is-on' : ''}`}
              aria-pressed={filter.categories.includes(category)}
              onClick={() => setFilter((f) => ({ ...f, categories: toggled(f.categories, category) }))}
            >
              <TypeGlyph type={category} size={12} />
              {categoryWord(category)}
              <span className="kchip__count">{categoryCounts.get(category) ?? 0}</span>
            </button>
          ))}
        </div>
      </fieldset>

      {topics.length > 0 ? (
        <fieldset className="kfilters__group">
          <legend className="kfilters__legend">{copy.topics}</legend>
          <div className="kchips">
            {topics.map(({ topic, count }) => (
              <button
                key={topic}
                type="button"
                className={`kchip${filter.topics.includes(topic) ? ' is-on' : ''}`}
                aria-pressed={filter.topics.includes(topic)}
                onClick={() => setFilter((f) => ({ ...f, topics: toggled(f.topics, topic) }))}
              >
                {topic}
                <span className="kchip__count">{count}</span>
              </button>
            ))}
          </div>
        </fieldset>
      ) : null}

      <fieldset className="kfilters__group">
        <legend className="kfilters__legend">{copy.folder}</legend>
        <ul className="kfolders">
          {folders.map(({ folder, count }) => (
            <li key={folder}>
              <label className="kfolders__row">
                <input
                  type="checkbox"
                  checked={filter.folders.includes(folder)}
                  onChange={() => setFilter((f) => ({ ...f, folders: toggled(f.folders, folder) }))}
                />
                <span className="kfolders__name">{folderWord(folder)}</span>
                <span className="t-caption t-secondary">{count}</span>
              </label>
            </li>
          ))}
        </ul>
      </fieldset>

      <div className="kfilters__group">
        <span className="kfilters__legend" id="klinks-label">
          {knowledgeCopy.linksMode.label}
        </span>
        <Segmented<LinkMode>
          label={knowledgeCopy.linksMode.label}
          value={display.linkMode}
          options={[
            { value: 'links', label: knowledgeCopy.linksMode.links },
            { value: 'linksAndSimilar', label: knowledgeCopy.linksMode.linksSimilar },
          ]}
          onChange={(linkMode) => update((d) => ({ ...d, linkMode }))}
        />
      </div>

      <div className="kfilters__group">
        <span className="kfilters__legend">{knowledgeCopy.color.label}</span>
        <Segmented<ColorMode>
          label={knowledgeCopy.color.label}
          value={display.colorMode}
          options={COLOR_MODES.map((mode) => ({ value: mode, label: knowledgeCopy.color[mode] }))}
          onChange={(colorMode) => update((d) => ({ ...d, colorMode }))}
        />
      </div>

      {withMedia > 0 || filter.withMedia ? (
        <label className="kfilters__toggle">
          <input
            type="checkbox"
            checked={filter.withMedia}
            onChange={(event) => setFilter((f) => ({ ...f, withMedia: event.target.checked }))}
          />
          {copy.media}
          <span className="t-caption t-secondary">{withMedia}</span>
        </label>
      ) : null}

      <label className="kfilters__toggle">
        <input
          type="checkbox"
          checked={filter.showExpired}
          onChange={(event) => setFilter((f) => ({ ...f, showExpired: event.target.checked }))}
        />
        {copy.expired}
      </label>

      <button
        type="button"
        className="button button--plain kfilters__reset"
        disabled={active === 0}
        onClick={() => setFilter(() => ({ categories: [], folders: [], topics: [], withMedia: false, showExpired: false }))}
      >
        {copy.reset}
      </button>
    </details>
  );
}
