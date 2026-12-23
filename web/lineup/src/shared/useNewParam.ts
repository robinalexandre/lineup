import { useEffect, useRef } from 'react';
import { useSearchParams } from 'react-router';

/**
 * `?new=1` opens a screen's creation form once, then leaves the address, so Back and a reload
 * never open it again. It waits for `ready`: the form needs the list's data.
 */
export function useNewParam(ready: boolean, open: () => void): void {
  const [search, setSearch] = useSearchParams();
  const asked = search.get('new') === '1';
  const latest = useRef(open);
  latest.current = open;
  useEffect(() => {
    if (!asked || !ready) return;
    latest.current();
    setSearch(
      (current) => {
        const next = new URLSearchParams(current);
        next.delete('new');
        return next;
      },
      { replace: true },
    );
  }, [asked, ready, setSearch]);
}
