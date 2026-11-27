import { useCallback, useEffect, useState } from 'react';

import { errorText } from '@/lib/act-answer';
import { formatUtc } from '@/lib/format';

export type LoadState<T> = { status: 'loading' } | { status: 'error'; message: string } | { status: 'ready'; data: T };

/**
 * Loads one Admin read when the tab opens, and again on `reload()` (after a save). A load that finishes after a newer
 * one started is ignored, so a slow answer never overwrites a fresher one.
 */
export function useLoad<T>(load: () => Promise<T>): { state: LoadState<T>; reload: () => void } {
  const [attempt, setAttempt] = useState(0);
  const [state, setState] = useState<LoadState<T>>({ status: 'loading' });

  useEffect(() => {
    let current = true;
    // A reload keeps showing the last answer until the new one arrives (no flicker after a save).
    load().then(
      (data) => {
        if (current) setState({ status: 'ready', data });
      },
      (error: unknown) => {
        if (current) setState({ status: 'error', message: errorText(error) });
      }
    );
    return () => {
      current = false;
    };
  }, [load, attempt]);

  const reload = useCallback(() => setAttempt((n) => n + 1), []);
  return { state, reload };
}

/**
 * Runs one save at a time and keeps its error to show next to the form. `run` resolves true when the save worked.
 */
export function useSave(): { busy: boolean; error: string | null; run: (action: () => Promise<unknown>) => Promise<boolean>; clear: () => void } {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const run = useCallback(async (action: () => Promise<unknown>) => {
    setBusy(true);
    setError(null);
    try {
      await action();
      return true;
    } catch (e) {
      setError(errorText(e));
      return false;
    } finally {
      setBusy(false);
    }
  }, []);
  const clear = useCallback(() => setError(null), []);
  return { busy, error, run, clear };
}

/** A UTC time as the Admin tables show it; blank stays blank. */
export const when = (iso: string | null): string => (iso ? formatUtc(iso) : '');
