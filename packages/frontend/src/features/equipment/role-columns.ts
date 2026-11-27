import { useContext, useEffect, useState } from 'react';

import { ProfileContext, type ProfileState } from '@/app/profile.context';
import { unwrapAct } from '@/lib/act-answer';
import { getRayfinClient } from '@/lib/rayfin-client';

import { COLUMNS, type SearchColumn } from './columns';

/** A search column's name in app.vw_equipment_search (snake_case) from its screen name (camelCase). */
export const viewColumn = (column: string): string => column.replace(/[A-Z]/g, (c) => `_${c.toLowerCase()}`);

/**
 * SRCH-10 (D-73): the columns the page opens with, from the caller's roles. The server has already combined the roles
 * (each column once, at its smallest position); ties are broken here by the page's standard column order. Names the
 * screen does not know are dropped. Returns null when nothing usable is mapped (the standard columns apply).
 */
export function roleColumns(mapped: readonly { columnKey: string; position: number }[]): SearchColumn[] | null {
  const order = new Map(COLUMNS.map((c, i) => [viewColumn(c.column), { column: c.column, index: i }]));
  const picked = mapped
    .map((m) => ({ ...m, def: order.get(m.columnKey) }))
    .filter((m): m is { columnKey: string; position: number; def: { column: SearchColumn; index: number } } => m.def !== undefined)
    .sort((a, b) => a.position - b.position || a.def.index - b.def.index)
    .map((m) => m.def.column);
  return picked.length > 0 ? picked : null;
}

const loadMine = async () => unwrapAct(await (await getRayfinClient()).functions.getMySearchColumns.invoke()).columns;

/** The profile, or "loading" where no provider is mounted (a screen rendered on its own, as in its tests). */
const useProfileState = (): ProfileState => useContext(ProfileContext)?.state ?? { status: 'loading' };

/**
 * Asks once, for a registered person, which columns their roles map. A person's own choice in the column chooser is
 * not remembered: the next visit opens with the mapped columns again (SRCH-10).
 */
export function useRoleColumns(load: () => Promise<readonly { columnKey: string; position: number }[]> = loadMine): SearchColumn[] | null {
  const state = useProfileState();
  const registered = state.status === 'ready' && state.profile.status === 'OK';
  const [columns, setColumns] = useState<SearchColumn[] | null>(null);
  useEffect(() => {
    if (!registered) return;
    let current = true;
    load().then(
      (mapped) => {
        if (current) setColumns(roleColumns(mapped));
      },
      () => undefined // no mapping read: the standard columns stay
    );
    return () => {
      current = false;
    };
  }, [registered, load]);
  return columns;
}

/** SRCH-11: why the two request buttons are greyed out for this person, or null when they may submit. */
export function useSubmitBlock(): string | null {
  const state = useProfileState();
  if (state.status === 'loading') return 'Checking what you may do…';
  if (state.status === 'error') return 'Your roles could not be loaded, so requests cannot be sent now.';
  if (state.profile.status !== 'OK') return 'You are not registered yet: request access first.';
  if (!state.profile.canSubmitRequests) return 'Your roles do not allow you to submit requests.';
  return null;
}
