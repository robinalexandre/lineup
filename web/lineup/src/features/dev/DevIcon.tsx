/**
 * The symbols only the Dev screens draw (check and step marks, change kinds, menu, external
 * link, copy), on the 24 × 24 grid of `design/Icon.tsx`, stroked with `currentColor`.
 */

import type { ReactElement } from 'react';
import { StatusGlyph } from '../../design/components';
import { runWorkStatus } from '../../shared/workStatus';

const PATHS = {
  passed: (
    <>
      <circle cx="12" cy="12" r="9" />
      <path d="m8 12.5 2.8 2.8L16.5 9.5" />
    </>
  ),
  failed: (
    <>
      <circle cx="12" cy="12" r="9" />
      <path d="m9 9 6 6M15 9l-6 6" />
    </>
  ),
  running: (
    <>
      <path d="M19.5 10a8 8 0 0 0-14.6-2.5" />
      <path d="M4.5 4v4h4" />
      <path d="M4.5 14a8 8 0 0 0 14.6 2.5" />
      <path d="M19.5 20v-4h-4" />
    </>
  ),
  queued: <circle cx="12" cy="12" r="9" strokeDasharray="2.2 2.6" />,
  skipped: (
    <>
      <circle cx="12" cy="12" r="9" />
      <path d="M8 12h8" />
    </>
  ),
  canceled: (
    <>
      <circle cx="12" cy="12" r="9" />
      <path d="m6 18 12-12" />
    </>
  ),
  expired: (
    <>
      <circle cx="11" cy="12" r="8" />
      <path d="M11 8v4l2.5 1.5M20 5v5M20 13v.5" />
    </>
  ),
  issues: (
    <>
      <path d="M12 3.5 21.5 20h-19z" />
      <path d="M12 10v4.5M12 17.2v.3" />
    </>
  ),
  unknown: (
    <>
      <circle cx="12" cy="12" r="9" />
      <path d="M9.5 9.5a2.5 2.5 0 1 1 3.5 2.3c-.7.3-1 .9-1 1.7M12 16.5v.3" />
    </>
  ),
  comment: (
    <>
      <path d="M4 5h16a1 1 0 0 1 1 1v10a1 1 0 0 1-1 1h-9l-5 4v-4H4a1 1 0 0 1-1-1V6a1 1 0 0 1 1-1z" />
    </>
  ),
  vote: <path d="M7 11v9H4v-9zM7 11l4-7c1.5 0 2.5 1 2.2 2.5L12.5 10H19a1.5 1.5 0 0 1 1.5 1.8l-1.6 6.7A2 2 0 0 1 17 20H7" />,
  arrow: <path d="M4 12h15M14 7l5 5-5 5" />,
  seal: (
    <>
      <path d="M12 2.5l2.3 1.7 2.8-.3.9 2.7 2.4 1.5-.7 2.8 1.1 2.6-2.2 1.8-.3 2.8-2.8.4L12 21.5l-2.3-1.8-2.8-.4-.3-2.8-2.2-1.8 1.1-2.6-.7-2.8 2.4-1.5.9-2.7 2.8.3z" />
      <path d="m8.5 12 2.5 2.5 4.5-5" />
    </>
  ),
  merge: (
    <>
      <circle cx="6" cy="5.5" r="2.5" />
      <circle cx="6" cy="18.5" r="2.5" />
      <circle cx="18" cy="12" r="2.5" />
      <path d="M6 8v8M6 8c0 3 3 4 9.5 4" />
    </>
  ),
  dot: <circle cx="12" cy="12" r="3" fill="currentColor" />,
  more: (
    <>
      <circle cx="5.5" cy="12" r="1.3" fill="currentColor" />
      <circle cx="12" cy="12" r="1.3" fill="currentColor" />
      <circle cx="18.5" cy="12" r="1.3" fill="currentColor" />
    </>
  ),
  external: (
    <>
      <path d="M13 4.5h6.5V11M19.5 4.5 11 13" />
      <path d="M17 14v4.5a1 1 0 0 1-1 1H5.5a1 1 0 0 1-1-1V8a1 1 0 0 1 1-1H10" />
    </>
  ),
  copy: (
    <>
      <rect x="8" y="8" width="12" height="12" rx="2" />
      <path d="M16 8V5a1 1 0 0 0-1-1H5a1 1 0 0 0-1 1v10a1 1 0 0 0 1 1h3" />
    </>
  ),
  filter: <path d="M4 6h16M7 12h10M10 18h4" />,
  stacked: <path d="M7 4v8a3 3 0 0 0 3 3h8M15 11.5l3.5 3.5-3.5 3.5" />,
  person: (
    <>
      <circle cx="12" cy="8" r="3.5" />
      <path d="M5 20a7 7 0 0 1 14 0" />
    </>
  ),
  clock: (
    <>
      <circle cx="12" cy="12" r="9" />
      <path d="M12 7v5l3 2" />
    </>
  ),
  building: (
    <>
      <path d="M4 20.5V5a1 1 0 0 1 1-1h8a1 1 0 0 1 1 1v15.5M14 9h5a1 1 0 0 1 1 1v10.5M2.5 20.5h19" />
      <path d="M7.5 8h3M7.5 12h3M7.5 16h3M17 13v.5M17 17v.5" />
    </>
  ),
  code: <path d="m8.5 7-5 5 5 5M15.5 7l5 5-5 5" />,
  computer: (
    <>
      <rect x="3" y="4.5" width="18" height="12" rx="1.5" />
      <path d="M9 20.5h6M12 16.5v4" />
    </>
  ),
  bellSlash: (
    <>
      <path d="M6 16V11a6 6 0 0 1 10.2-4.3M18 11v5l1.5 2H8" />
      <path d="M10 20.5a2 2 0 0 0 4 0M3.5 3.5l17 17" />
    </>
  ),
  moon: <path d="M19.5 14.5A8 8 0 0 1 9.5 4.5a8 8 0 1 0 10 10z" />,
  tag: (
    <>
      <path d="M3.5 12.5V4.5a1 1 0 0 1 1-1h8l8 8-9 9z" />
      <circle cx="8" cy="8" r="1.3" />
    </>
  ),
  sparkles: (
    <>
      <path d="M11 3.5 12.8 9 18.5 11 12.8 13 11 18.5 9.2 13 3.5 11 9.2 9z" />
      <path d="M18.5 15.5v5M16 18h5" />
    </>
  ),
} satisfies Record<string, ReactElement>;

export type DevIconName = keyof typeof PATHS;

export function DevIcon({ name, size = 16, label }: { name: DevIconName; size?: number; label?: string }) {
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      fill="none"
      stroke="currentColor"
      strokeWidth={1.9}
      strokeLinecap="round"
      strokeLinejoin="round"
      className="icon"
      role={label ? 'img' : undefined}
      aria-label={label}
      aria-hidden={label ? undefined : true}
      focusable="false"
    >
      {PATHS[name]}
    </svg>
  );
}

/**
 * A check's, a job step's or a run step's mark: the shared status glyph (DESIGN §4.2). The row
 * says the state in words beside it, so the glyph is not read twice.
 */
export function Mark({ state }: { state: string }) {
  return (
    <span className="dev-mark">
      <StatusGlyph work={runWorkStatus(state)} decorative />
    </span>
  );
}
