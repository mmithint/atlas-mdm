/**
 * The pieces of `mig/gold-v2`'s `features/field/field-model.ts` that the New heater form's location and photo steps
 * use, copied as they are (our Field view was redesigned and no longer has them).
 */
export type SearchMode = 'MANUAL_FACILITY' | 'MANUAL_WELL' | 'GEO_FACILITY' | 'GEO_WELL';

/** Field 1 of the client's form, with its exact labels (02_FIELD_CATALOG, B02 to B05). */
export const SEARCH_MODES: readonly { mode: SearchMode; label: string; place: 'FACILITY' | 'WELL'; geo: boolean }[] = [
  { mode: 'MANUAL_FACILITY', label: 'Manual - Facility', place: 'FACILITY', geo: false },
  { mode: 'MANUAL_WELL', label: 'Manual - Well pad', place: 'WELL', geo: false },
  { mode: 'GEO_FACILITY', label: 'Geolocation - Facility', place: 'FACILITY', geo: true },
  { mode: 'GEO_WELL', label: 'Geolocation - Well pad', place: 'WELL', geo: true },
];

/** The four photo slots (fields 50 to 53) and whether the demo "read details" panel sits on them (FV-13). */
export const PHOTO_SLOTS: readonly { slot: string; label: string; nameplate: boolean }[] = [
  { slot: 'VESSEL_NAMEPLATE', label: 'Vessel Nameplate', nameplate: true },
  { slot: 'BURNER_NAMEPLATES', label: 'Burner Nameplate(s)', nameplate: true },
  { slot: 'FACILITY_SIGNAGE', label: 'Facility Signage', nameplate: false },
  { slot: 'WIDE_VIEW', label: 'Wide Images of Equipment', nameplate: false },
];

/** FV-13: the fixed sample the "Read details from photo" panel shows, labelled on screen as a demo. */
export const AI_SAMPLE: readonly { fieldCode: string; label: string; value: string }[] = [
  { fieldCode: 'MANUFACTURER', label: 'Manufacturer', value: 'SAMPLE MANUFACTURER' },
  { fieldCode: 'MODEL_NUMBER', label: 'Model', value: 'SAMPLE-MODEL-1' },
  { fieldCode: 'SERIAL_NUMBER', label: 'Serial number', value: 'SAMPLE-SN-0001' },
  { fieldCode: 'NATIONAL_BOARD_NUMBER', label: 'National Board number', value: 'SAMPLE-NB-0001' },
];

export function newVisitId(): string {
  return crypto.randomUUID();
}
