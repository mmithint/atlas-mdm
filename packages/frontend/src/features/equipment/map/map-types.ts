/**
 * The Equipment map's data (proposed function `getEquipmentMap`, see lib/preview-functions.ts).
 *
 * The map joins these rows to the Equipment search rows by `equipmentId`, so the search, the Filter panel and the
 * stats cards keep deciding which heaters show; this read only adds where each one is and the map's own layers.
 * Coordinates are WGS84 decimal degrees. A heater with no coordinates comes back with nulls, never left out.
 */

export interface EquipmentLocation {
  equipmentId: number;
  latitude: number | null;
  longitude: number | null;
  businessUnit: string | null;
  subAsset: string | null;
  facility: string | null;
  /** Key fields (manufacturer, model, serial, heat duty, fired/unfired) marked Verified Correct. */
  keyFieldsVerified: number;
  keyFieldsTotal: number;
  lastVerifiedAtUtc: string | null;
  lastVerifiedBy: string | null;
}

/** A facility's outline: one closed ring of [longitude, latitude]. */
export interface FacilityArea {
  facilityId: string;
  name: string;
  businessUnit: string;
  subAsset: string;
  ring: [number, number][];
}

export type HazardKind = 'H2S' | 'HIGH_PRESSURE' | 'HOT_WORK';

/** A circular hazard zone around a unit or a pad. */
export interface HazardZone {
  zoneId: string;
  kind: HazardKind;
  name: string;
  latitude: number;
  longitude: number;
  radiusM: number;
  permitRef: string;
  permitTitle: string;
}

export interface EquipmentMapData {
  locations: EquipmentLocation[];
  facilities: FacilityArea[];
  hazardZones: HazardZone[];
}
