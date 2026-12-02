/**
 * Which heaters have coordinates, once the map has read them. The Filter panel's "Map location" facet reads it, so
 * the map's "8 heaters have no location" banner can open List view filtered to those heaters. A lookup kept with
 * the page, not a store: it is filled again from the map read each time.
 */
let located: ReadonlySet<number> | null = null;

export const setLocated = (ids: Iterable<number>): void => {
  located = new Set(ids);
};

/** 'known' (on the map), 'missing' (no coordinates) or null (the map has not been read yet). */
export const locationStatusOf = (equipmentId: number): 'known' | 'missing' | null => (located === null ? null : located.has(equipmentId) ? 'known' : 'missing');
