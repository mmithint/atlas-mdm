/**
 * Sample locations for the Equipment map (proposed function `getEquipmentMap`). Synthetic only: no real names,
 * IDs or coordinates of any asset. Six facilities in a West Texas / SE New Mexico-like area, pads 1 to 10 miles
 * apart, several heaters on each pad; 8 heaters have no coordinates; 5 hazard zones.
 *
 * The positions are fixed (seeded), so a reload shows the same map. The verification facts come from the demo
 * store, so marking a field in Field view moves the heater's pin to its new band.
 */
import type { EquipmentLocation, EquipmentMapData, FacilityArea, HazardZone } from '@/features/equipment/map/map-types';

import { demo, displayNameOf } from './demo-store';

const BU = 'Permian West (SYN)';

const FACILITIES: readonly { id: string; name: string; subAsset: string; lat: number; lon: number }[] = [
  { id: 'SYN-FAC-01', name: 'Red Mesa CTB', subAsset: 'Delaware North', lat: 32.205, lon: -103.775 },
  { id: 'SYN-FAC-02', name: 'Coyote Draw Pad', subAsset: 'Delaware North', lat: 32.248, lon: -103.712 },
  { id: 'SYN-FAC-03', name: 'Salt Flat Battery', subAsset: 'Delaware North', lat: 32.162, lon: -103.69 },
  { id: 'SYN-FAC-04', name: 'Juniper Pad', subAsset: 'Delaware South', lat: 32.118, lon: -103.812 },
  { id: 'SYN-FAC-05', name: 'Sandhill CTB', subAsset: 'Delaware South', lat: 32.071, lon: -103.64 },
  { id: 'SYN-FAC-06', name: 'Mustang Tank Battery', subAsset: 'Central Basin', lat: 32.296, lon: -103.598 },
];

/** Heaters with no coordinates yet (8 of 60). */
const NO_COORDS = new Set([6, 14, 23, 31, 38, 45, 52, 59]);
const KEY_FIELDS = 5;

/** A small seeded random generator (mulberry32), so the layout is the same on every load. */
function seeded(seed: number): () => number {
  let a = seed;
  return () => {
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const M_PER_DEG_LAT = 111_320;
const offset = (lat: number, lon: number, northM: number, eastM: number): [number, number] => [
  lat + northM / M_PER_DEG_LAT,
  lon + eastM / (M_PER_DEG_LAT * Math.cos((lat * Math.PI) / 180)),
];

interface Placed {
  facility: (typeof FACILITIES)[number];
  lat: number;
  lon: number;
}

function placeHeaters(ids: readonly number[]): Map<number, Placed> {
  const rand = seeded(7);
  const placed = new Map<number, Placed>();
  const perFacility = new Map<string, number>();
  for (const id of ids) {
    if (NO_COORDS.has(id)) continue;
    const facility = FACILITIES[id % FACILITIES.length]!;
    const k = perFacility.get(facility.id) ?? 0;
    perFacility.set(facility.id, k + 1);
    // Units sit round the pad's centre, 40 to 260 m out, a little off a ring so they read as a real pad.
    const angle = k * 2.3 + rand() * 0.6;
    const dist = 40 + k * 22 + rand() * 30;
    const [lat, lon] = offset(facility.lat, facility.lon, Math.sin(angle) * dist, Math.cos(angle) * dist);
    placed.set(id, { facility, lat, lon });
  }
  return placed;
}

function outline(f: (typeof FACILITIES)[number], units: readonly Placed[]): FacilityArea {
  const rand = seeded(f.id.length * 31 + f.lat * 1000);
  let reach = 120;
  for (const u of units) {
    const north = (u.lat - f.lat) * M_PER_DEG_LAT;
    const east = (u.lon - f.lon) * M_PER_DEG_LAT * Math.cos((f.lat * Math.PI) / 180);
    reach = Math.max(reach, Math.hypot(north, east));
  }
  // An irregular octagon a little wider than the outermost unit.
  const ring: [number, number][] = [];
  for (let i = 0; i < 8; i++) {
    const a = (i / 8) * Math.PI * 2 + 0.2;
    const r = reach + 80 + rand() * 60;
    const [lat, lon] = offset(f.lat, f.lon, Math.sin(a) * r, Math.cos(a) * r);
    ring.push([lon, lat]);
  }
  ring.push(ring[0]!);
  return { facilityId: f.id, name: f.name, businessUnit: BU, subAsset: f.subAsset, ring };
}

function hazards(): HazardZone[] {
  const at = (i: number, north: number, east: number) => offset(FACILITIES[i]!.lat, FACILITIES[i]!.lon, north, east);
  const z = (zoneId: string, kind: HazardZone['kind'], name: string, [latitude, longitude]: [number, number], radiusM: number, permitRef: string, permitTitle: string): HazardZone => ({
    zoneId,
    kind,
    name,
    latitude,
    longitude,
    radiusM,
    permitRef,
    permitTitle,
  });
  return [
    z('SYN-HZ-01', 'H2S', 'Red Mesa sour gas', at(0, 40, -30), 320, 'SYN-PTW-1042', 'H2S entry permit'),
    z('SYN-HZ-02', 'HIGH_PRESSURE', 'Coyote Draw separator', at(1, -20, 60), 180, 'SYN-PTW-1077', 'Pressure work permit'),
    z('SYN-HZ-03', 'HOT_WORK', 'Salt Flat burner repair', at(2, 10, 10), 120, 'SYN-PTW-1103', 'Hot work permit'),
    z('SYN-HZ-04', 'H2S', 'Sandhill flare', at(4, -60, -80), 450, 'SYN-PTW-1120', 'H2S entry permit'),
    z('SYN-HZ-05', 'HIGH_PRESSURE', 'Mustang header', at(5, 30, 40), 220, 'SYN-PTW-1131', 'Pressure work permit'),
  ];
}

/** The newest mark on any of the heater's fields: when it was last verified and by whom. */
function lastMark(equipmentId: number): { at: string; by: string } | null {
  const fields = demo().marks.get(equipmentId);
  if (!fields) return null;
  let latest: { at: string; by: string } | null = null;
  for (const m of fields.values()) if (!latest || m.atUtc > latest.at) latest = { at: m.atUtc, by: m.by };
  return latest;
}

export function equipmentMap(): EquipmentMapData {
  const heaters = demo().heaters;
  const placed = placeHeaters(heaters.map((h) => h.equipmentId));
  const locations: EquipmentLocation[] = heaters.map((h) => {
    const p = placed.get(h.equipmentId);
    const mark = lastMark(h.equipmentId);
    return {
      equipmentId: h.equipmentId,
      latitude: p?.lat ?? null,
      longitude: p?.lon ?? null,
      businessUnit: p ? BU : null,
      subAsset: p?.facility.subAsset ?? null,
      facility: p?.facility.name ?? null,
      keyFieldsVerified: Math.round(((h.verificationPct ?? 0) / 100) * KEY_FIELDS),
      keyFieldsTotal: KEY_FIELDS,
      lastVerifiedAtUtc: mark?.at ?? null,
      lastVerifiedBy: mark ? displayNameOf(mark.by) : null,
    };
  });
  const facilities = FACILITIES.map((f) => outline(f, [...placed.values()].filter((p) => p.facility.id === f.id)));
  return { locations, facilities, hazardZones: hazards() };
}
