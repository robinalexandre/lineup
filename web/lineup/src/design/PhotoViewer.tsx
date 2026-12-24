/**
 * An image of the hub over the whole window (the native full-screen viewer): fitted, a click
 * or the + / − keys zoom in and out, the wheel zooms too, Escape or a click outside closes.
 */

import { useEffect, useRef, useState, type WheelEvent } from 'react';
import { createPortal } from 'react-dom';
import { useHubImage } from '../api/images';
import { Icon } from './Icon';
import './photo-viewer.css';

const MIN = 1;
const MAX = 4;

export interface PhotoViewerWords {
  close: string;
  zoomIn: string;
  zoomOut: string;
}

export function PhotoViewer({
  path,
  title,
  words,
  onClose,
}: {
  path: string | null;
  title: string;
  words: PhotoViewerWords;
  onClose: () => void;
}) {
  const { url } = useHubImage(path);
  const [zoom, setZoom] = useState(1);
  const close = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    const previous = document.activeElement as HTMLElement | null;
    close.current?.focus();
    return () => previous?.focus?.();
  }, []);

  const clamp = (value: number) => Math.min(MAX, Math.max(MIN, value));
  const onWheel = (event: WheelEvent) => setZoom((current) => clamp(current * (event.deltaY < 0 ? 1.15 : 1 / 1.15)));

  return createPortal(
    <div
      className="photo-viewer"
      role="dialog"
      aria-modal="true"
      aria-label={title}
      onKeyDown={(event) => {
        event.stopPropagation();
        if (event.key === 'Escape') onClose();
        else if (event.key === '+' || event.key === '=') setZoom((current) => clamp(current * 1.5));
        else if (event.key === '-') setZoom((current) => clamp(current / 1.5));
        else if (event.key === 'Tab') event.preventDefault();
      }}
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) onClose();
      }}
    >
      <div className="photo-viewer__bar">
        <button
          type="button"
          className="button button--icon photo-viewer__button"
          aria-label={zoom > 1 ? words.zoomOut : words.zoomIn}
          onClick={() => setZoom((current) => (current > 1 ? 1 : 2))}
        >
          <Icon name={zoom > 1 ? 'minus' : 'plus'} size={18} />
        </button>
        <button ref={close} type="button" className="button button--icon photo-viewer__button" aria-label={words.close} onClick={onClose}>
          <Icon name="close" size={18} />
        </button>
      </div>
      <div className={`photo-viewer__stage${zoom > 1 ? ' is-zoomed' : ''}`} onWheel={onWheel}>
        {url ? (
          <img
            src={url}
            alt={title}
            className="photo-viewer__image"
            style={{ transform: `scale(${zoom})` }}
            onClick={() => setZoom((current) => (current > 1 ? 1 : 2))}
          />
        ) : (
          <span className="photo-viewer__spinner" aria-label={title} />
        )}
      </div>
    </div>,
    document.body,
  );
}
