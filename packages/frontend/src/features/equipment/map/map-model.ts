/**
 * The Equipment map's pure logic: verification bands, joining search rows to locations, what is in view, sorting,
 * distances, circles and the GeoJSON the map draws. No map library here, so it can be tested on its own.
 */
import type { SearchRow } from '../equipment-api';

import type { EquipmentLocation, EquipmentMapData, HazardKind, HazardZone } from './map-types';

/** Same bands as the Filter panel's verification facet (facets.ts): done = 100%, part = 50 to 99%, low = under 50%. */
export type Band = 'low' | 'part' | 'done';

export const bandOf = (pct: number | null): Band => (pct !== null && pct >= 100 ? 'done' : pct !== null && pct >= 50 ? 'part' : 'low');

export const BANDS: Record<Band, { label: string; range: string; token: string }> = {
  low: { label: 'Under 50%', range: '0–49%', token: '--color-danger-solid' },
  part: { label: '50–99%', range: '50–99%', token: '--color-warning-solid' },
  done: { label: 'Verified', range: '100%', token: '--color-success-solid' },
};

export const BAND_ORDER: readonly Band[] = ['low', 'part', 'done'];

export type Glyph = 'heater' | 'vessel' | 'reboiler';

/** The small glyph inside a pin. Every class shares the pin shape; only the glyph changes. */
export function glyphOf(equipClass: string | null): Glyph {
  const c = (equipClass ?? '').toUpperCase();
  if (c.includes('REBOIL')) return 'reboiler';
  if (c.includes('VESSEL') || c.includes('TREATER') || c.includes('SEPARATOR')) return 'vessel';
  return 'heater';
}

export const GLYPH_LABEL: Record<Glyph, string> = { heater: 'Heater', vessel: 'Vessel', reboiler: 'Reboiler' };

export const HAZARD_LABEL: Record<HazardKind, string> = { H2S: 'H2S', HIGH_PRESSURE: 'High pressure', HOT_WORK: 'Hot work' };

/** One heater on the map: its search row and, when known, where it is. */
export interface MapUnit {
  id: number;
  row: SearchRow;
  loc: EquipmentLocation | null;
  /** [longitude, latitude]; null when the heater has no coordinates. */
  at: [number, number] | null;
  pct: number | null;
  band: Band;
  glyph: Glyph;
}

export function joinUnits(rows: readonly SearchRow[], data: EquipmentMapData): MapUnit[] {
  const byId = new Map(data.locations.map((l) => [l.equipmentId, l]));
  return rows.map((row) => {
    const loc = byId.get(row.equipmentId) ?? null;
    const at: [number, number] | null = loc && loc.latitude !== null && loc.longitude !== null ? [loc.longitude, loc.latitude] : null;
    return { id: row.equipmentId, row, loc, at, pct: row.verificationPct, band: bandOf(row.verificationPct), glyph: glyphOf(row.equipClass) };
  });
}

/** "SYN-EQ-0012, 40% verified": the accessible name of a pin and a row. */
export const unitName = (u: MapUnit): string =>
  `${u.row.equipmentNumber ?? `Equipment ${u.id}`}, ${u.pct === null ? 'verification not available' : `${Math.round(u.pct)}% verified`}`;

export const facilityPath = (loc: EquipmentLocation | null): string[] =>
  loc ? [loc.businessUnit, loc.subAsset, loc.facility].filter((s): s is string => !!s) : [];

/** West, south, east, north. */
export type Bounds = [number, number, number, number];

export const inBounds = (at: [number, number], b: Bounds): boolean => at[0] >= b[0] && at[0] <= b[2] && at[1] >= b[1] && at[1] <= b[3];

export function boundsOf(points: readonly [number, number][]): Bounds | null {
  if (points.length === 0) return null;
  let [w, s, e, n] = [Infinity, Infinity, -Infinity, -Infinity];
  for (const [x, y] of points) {
    w = Math.min(w, x);
    e = Math.max(e, x);
    s = Math.min(s, y);
    n = Math.max(n, y);
  }
  return [w, s, e, n];
}

const R_MILES = 3958.8;
/** Great-circle distance in miles between two [longitude, latitude] points. */
export function milesBetween(a: [number, number], b: [number, number]): number {
  const rad = (d: number) => (d * Math.PI) / 180;
  const dLat = rad(b[1] - a[1]);
  const dLon = rad(b[0] - a[0]);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a[1])) * Math.cos(rad(b[1])) * Math.sin(dLon / 2) ** 2;
  return 2 * R_MILES * Math.asin(Math.sqrt(h));
}

export const metresBetween = (a: [number, number], b: [number, number]): number => milesBetween(a, b) * 1609.344;

export type SortKey = 'verification' | 'distance' | 'requests';

export const SORTS: readonly { key: SortKey; label: string }[] = [
  { key: 'verification', label: 'Verification % (low to high)' },
  { key: 'distance', label: 'Distance' },
  { key: 'requests', label: 'Open requests' },
];

export function sortUnits(units: readonly MapUnit[], key: SortKey, origin: [number, number] | null): MapUnit[] {
  const pct = (u: MapUnit) => u.pct ?? -1;
  const dist = (u: MapUnit) => (origin && u.at ? milesBetween(origin, u.at) : Infinity);
  const byNumber = (a: MapUnit, b: MapUnit) => (a.row.equipmentNumber ?? '').localeCompare(b.row.equipmentNumber ?? '', undefined, { numeric: true });
  return [...units].sort((a, b) => {
    if (key === 'verification') return pct(a) - pct(b) || byNumber(a, b);
    if (key === 'distance') return dist(a) - dist(b) || byNumber(a, b);
    return b.row.openRequestCount - a.row.openRequestCount || pct(a) - pct(b) || byNumber(a, b);
  });
}

/** A closed ring approximating a circle of `radiusM` metres round [longitude, latitude]. */
export function circleRing(center: [number, number], radiusM: number, steps = 64): [number, number][] {
  const [lon, lat] = center;
  const dLat = radiusM / 111_320;
  const dLon = radiusM / (111_320 * Math.cos((lat * Math.PI) / 180));
  const ring: [number, number][] = [];
  for (let i = 0; i <= steps; i++) {
    const a = (i / steps) * Math.PI * 2;
    ring.push([lon + Math.cos(a) * dLon, lat + Math.sin(a) * dLat]);
  }
  return ring;
}

export const formatRadius = (m: number): string => (m >= 1000 ? `${(m / 1000).toFixed(1)} km` : `${Math.round(m)} m`);

export const unitsInZone = (zone: HazardZone, units: readonly MapUnit[]): MapUnit[] =>
  units.filter((u) => u.at && metresBetween(u.at, [zone.longitude, zone.latitude]) <= zone.radiusM);

/* ---- GeoJSON ---------------------------------------------------------------------------------------------------- */

type Point = GeoJSON.Feature<GeoJSON.Point, { id: number; band: Band; low: number; part: number; done: number }>;

/** The pins. `low`, `part` and `done` are 1 or 0 so the clusters can count each band (clusterProperties). */
export function unitsCollection(units: readonly MapUnit[]): GeoJSON.FeatureCollection<GeoJSON.Point> {
  const features: Point[] = [];
  for (const u of units) {
    if (!u.at) continue;
    features.push({
      type: 'Feature',
      id: u.id,
      geometry: { type: 'Point', coordinates: u.at },
      properties: { id: u.id, band: u.band, low: u.band === 'low' ? 1 : 0, part: u.band === 'part' ? 1 : 0, done: u.band === 'done' ? 1 : 0 },
    });
  }
  return { type: 'FeatureCollection', features };
}

export function facilitiesCollection(data: EquipmentMapData): GeoJSON.FeatureCollection {
  return {
    type: 'FeatureCollection',
    features: data.facilities.map((f) => ({ type: 'Feature', geometry: { type: 'Polygon', coordinates: [f.ring] }, properties: { name: f.name } })),
  };
}

export function hazardsCollection(zones: readonly HazardZone[]): GeoJSON.FeatureCollection {
  return {
    type: 'FeatureCollection',
    features: zones.map((z) => ({
      type: 'Feature',
      geometry: { type: 'Polygon', coordinates: [circleRing([z.longitude, z.latitude], z.radiusM)] },
      properties: { zoneId: z.zoneId, kind: z.kind },
    })),
  };
}

export function hazardLabelsCollection(zones: readonly HazardZone[]): GeoJSON.FeatureCollection {
  return {
    type: 'FeatureCollection',
    features: zones.map((z) => ({
      type: 'Feature',
      // The label sits on the zone's northern edge, so it never covers the pins inside.
      geometry: { type: 'Point', coordinates: [z.longitude, z.latitude + z.radiusM / 111_320] },
      properties: { zoneId: z.zoneId, label: `${HAZARD_LABEL[z.kind]} · ${formatRadius(z.radiusM)}` },
    })),
  };
}

export function meCollection(me: { at: [number, number]; accuracyM: number } | null): GeoJSON.FeatureCollection {
  if (!me) return { type: 'FeatureCollection', features: [] };
  return {
    type: 'FeatureCollection',
    features: [
      { type: 'Feature', geometry: { type: 'Polygon', coordinates: [circleRing(me.at, Math.max(me.accuracyM, 15))] }, properties: { kind: 'accuracy' } },
      { type: 'Feature', geometry: { type: 'Point', coordinates: me.at }, properties: { kind: 'dot' } },
    ],
  };
}
