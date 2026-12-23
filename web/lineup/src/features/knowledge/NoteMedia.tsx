/**
 * The pictures and videos of a fiche (DESIGN §7.12.7): a picture fits the card and opens over
 * the whole window; a video says its size and is fetched only when it is played. What they
 * show is written in the fiche's text, just below.
 */

import { useState } from 'react';
import { useHubImage } from '../../api/images';
import { noteMediaPath, type KBMedia } from '../../api/kb';
import { Icon } from '../../design/Icon';
import { PhotoViewer } from '../../design/PhotoViewer';
import { knowledgeCopy } from './copy';
import { megabytes } from './model';

/** A video of 25 MB on a slow connection. */
const VIDEO_TIMEOUT = 180_000;

export function NoteMedia({ id, title, items }: { id: string; title: string; items: KBMedia[] }) {
  const [open, setOpen] = useState<KBMedia | null>(null);
  const copy = knowledgeCopy.media;
  if (items.length === 0) return null;
  return (
    <section className="kmedia" aria-label={copy.title}>
      {items.map((item) =>
        item.kind === 'image' ? (
          <Picture key={item.n} path={noteMediaPath(id, item)} name={item.name || title} onOpen={() => setOpen(item)} />
        ) : (
          <Video key={item.n} path={noteMediaPath(id, item)} name={item.name || title} bytes={item.bytes} />
        ),
      )}
      {open ? (
        <PhotoViewer path={noteMediaPath(id, open)} title={open.name || title} words={copy} onClose={() => setOpen(null)} />
      ) : null}
    </section>
  );
}

function Picture({ path, name, onOpen }: { path: string; name: string; onOpen: () => void }) {
  const { url, failed } = useHubImage(path);
  if (failed) return <p className="kpanel__note">{knowledgeCopy.media.imageFailed(name)}</p>;
  if (!url) return <span className="hub-image hub-image--loading" aria-hidden="true" />;
  return (
    <button type="button" className="kmedia__picture" onClick={onOpen} aria-label={knowledgeCopy.media.open(name)} title={name}>
      <img src={url} alt={name} className="hub-image" />
    </button>
  );
}

function Video({ path, name, bytes }: { path: string; name: string; bytes: number }) {
  const [asked, setAsked] = useState(false);
  const [unreadable, setUnreadable] = useState(false);
  const { url, failed } = useHubImage(asked ? path : null, VIDEO_TIMEOUT);
  const copy = knowledgeCopy.media;
  if (failed) return <p className="kpanel__note">{copy.videoFailed(name)}</p>;
  if (url && unreadable) {
    return (
      <p className="kpanel__note">
        {copy.videoUnreadable(name)}{' '}
        <a className="kmd__link" href={url} download={name}>
          {copy.save}
        </a>
      </p>
    );
  }
  if (url) {
    return <video className="kmedia__video" src={url} controls autoPlay playsInline aria-label={name} onError={() => setUnreadable(true)} />;
  }
  return (
    <button type="button" className="kmedia__play" disabled={asked} aria-busy={asked} onClick={() => setAsked(true)} aria-label={copy.play(name)}>
      <Icon name="play" size={22} />
      <span className="kmedia__name">{name}</span>
      <span className="t-caption t-secondary">{asked ? copy.loading : megabytes(bytes)}</span>
    </button>
  );
}
