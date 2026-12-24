/** What Lineup does, its words, and where to go next. */

import { useState } from 'react';
import { Link } from 'react-router';
import { paths } from '../../app/links';
import { Icon } from '../../design/Icon';
import { useNarrow } from '../../shared/hooks';
import { shellCopy } from '../../shell/copy';
import { KNOWLEDGE, offered, PERSO_PLACES, PORTRAIT, PRO_PLACES, type Place } from '../../shell/places';
import { ShortcutHelp } from '../../shell/ShortcutHelp';
import { DOCS } from '../settings/featureList';
import { helpCopy as copy } from './copy';
import './help.css';

export function HelpScreen() {
  const narrow = useNarrow();
  const [shortcuts, setShortcuts] = useState(false);
  const served = (place: Place | undefined, text: string) => (place && offered(place) ? [{ term: place.title, text, to: place.to }] : []);
  const place = (id: Place['id']) => PRO_PLACES.concat(PERSO_PLACES).find((candidate) => candidate.id === id);
  const words = [
    { ...copy.today, to: paths.today() },
    { ...copy.handoff, to: paths.handoffs() },
    { ...copy.session, to: paths.sessions() },
    { ...copy.pullRequests, to: paths.pullRequests() },
    { ...copy.assistant, to: paths.chat() },
    ...served(place('pipelines'), copy.pipelines),
    ...served(place('watches'), copy.watches),
    ...served(KNOWLEDGE, copy.knowledge),
    ...served(PORTRAIT, copy.portrait),
  ];
  return (
    <section className="help" aria-labelledby="help-title">
      {/* A phone's top bar says it. */}
      <h1 className={narrow ? 'visually-hidden' : 't-large-title screen-title'} id="help-title">
        {shellCopy.place.help}
      </h1>
      <p className="t-title3">{copy.intro}</p>
      <div className="help__group">
        <h2 className="t-section-header">{copy.words}</h2>
        <dl className="help__words">
          {words.map((word) => (
            <div key={word.term}>
              <dt className="t-headline">
                <Link to={word.to}>{word.term}</Link>
              </dt>
              <dd className="t-secondary">{word.text}</dd>
            </div>
          ))}
        </dl>
      </div>
      <div className="help__group">
        <h2 className="t-section-header">{copy.start}</h2>
        <div className="help__links">
          <Link to={paths.devices()} className="button">
            <Icon name="laptop" size={14} />
            {copy.connect}
          </Link>
          {narrow ? null : (
            <button type="button" className="button" onClick={() => setShortcuts(true)}>
              <Icon name="command" size={14} />
              {copy.shortcuts}
            </button>
          )}
          <a href={DOCS} target="_blank" rel="noopener noreferrer" className="button">
            <Icon name="guides" size={14} />
            {copy.docs}
          </a>
        </div>
      </div>
      {shortcuts ? <ShortcutHelp onClose={() => setShortcuts(false)} /> : null}
    </section>
  );
}
