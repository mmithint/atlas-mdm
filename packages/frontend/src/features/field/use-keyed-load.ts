import { useEffect, useState } from 'react';

import { errorText } from '@/lib/act-answer';

export type Load<T> = { status: 'idle' } | { status: 'loading' } | { status: 'error'; message: string } | { status: 'ready'; data: T };

type Settled<T> = { key: string; ok: true; data: T } | { key: string; ok: false; message: string };

/**
 * Loads one thing for the current `key` (null = nothing to load). The state only changes when an answer arrives; while
 * the answer for the current key is not there yet, the result reads "loading". An answer for an older key is ignored, so
 * a slow answer never overwrites a fresher one.
 */
export function useKeyedLoad<T>(key: string | null, load: () => Promise<T>): Load<T> {
  const [settled, setSettled] = useState<Settled<T> | null>(null);

  useEffect(() => {
    if (key === null) return;
    let current = true;
    load().then(
      (data) => {
        if (current) setSettled({ key, ok: true, data });
      },
      (e: unknown) => {
        if (current) setSettled({ key, ok: false, message: errorText(e) });
      }
    );
    return () => {
      current = false;
    };
    // `load` is a fresh closure on each render; the key names everything it depends on
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key]);

  if (key === null) return { status: 'idle' };
  if (!settled || settled.key !== key) return { status: 'loading' };
  return settled.ok ? { status: 'ready', data: settled.data } : { status: 'error', message: settled.message };
}
