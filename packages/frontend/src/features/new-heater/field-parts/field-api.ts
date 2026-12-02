/**
 * PREVIEW version of the Field view calls the New heater form uses (locations, nearest locations, photo upload):
 * sample data, no server. To go live, point the imports back at `mig/gold-v2`'s `features/field/field-api.ts`.
 */
export type CascadePart = 'BU' | 'SUB_ASSET' | 'FACILITY' | 'WELL';

export interface FieldLocation {
  code: string;
  label: string;
  atlasFlocId: number | null;
  primaryFlocClass: string | null;
  heaterCount: number;
}
export interface NearestLocation extends FieldLocation {
  buCode: string | null;
  subAssetCode: string | null;
  latitude: number | null;
  longitude: number | null;
  distanceMiles: number | null;
}
export interface UploadInput {
  submissionId: string;
  photoSlot: string;
  fileName: string;
  contentType: string;
  dataBase64: string;
  capturedAtUtc: string;
}

const loc = (code: string, label: string, atlasFlocId: number | null = null, heaterCount = 0): FieldLocation => ({ code, label, atlasFlocId, primaryFlocClass: null, heaterCount });

const BUS = [loc('PERMIAN', 'Permian (sample)'), loc('DJ', 'DJ Basin (sample)')];
const SUB_ASSETS: Record<string, FieldLocation[]> = {
  PERMIAN: [loc('DELAWARE', 'Delaware Basin'), loc('MIDLAND', 'Midland Basin')],
  DJ: [loc('WATTENBERG', 'Wattenberg')],
};
const PLACES: Record<string, FieldLocation[]> = {
  DELAWARE: [loc('CF-101', 'Cedar Flats CTB', 9101, 4), loc('RR-220', 'Red Ridge CTB', 9102, 2)],
  MIDLAND: [loc('SS-310', 'Spring Station', 9103, 3)],
  WATTENBERG: [loc('WB-12', 'Wattenberg Pad 12', 9104, 1)],
};
const WELLS: Record<string, FieldLocation[]> = {
  DELAWARE: [loc('CF-101-W1', 'Cedar Flats 1H', 9201, 1), loc('CF-101-W2', 'Cedar Flats 2H', 9202, 0)],
  MIDLAND: [loc('SS-310-W1', 'Spring 4H', 9203, 1)],
  WATTENBERG: [loc('WB-12-W1', 'Wattenberg 12-1', 9204, 0)],
};

const later = <T,>(v: T): Promise<T> => Promise.resolve(v);

export const loadLocations = (part: CascadePart, bu: string, subAsset: string, _all: boolean): Promise<FieldLocation[]> => {
  if (part === 'BU') return later(BUS);
  if (part === 'SUB_ASSET') return later(SUB_ASSETS[bu] ?? []);
  return later((part === 'FACILITY' ? PLACES : WELLS)[subAsset] ?? []);
};

export const loadNearest = (part: 'FACILITY' | 'WELL', _latitude: number, _longitude: number): Promise<NearestLocation[]> =>
  later(
    (part === 'FACILITY' ? PLACES : WELLS).DELAWARE!.map((l, i) => ({ ...l, buCode: 'PERMIAN', subAssetCode: 'DELAWARE', latitude: 31.9, longitude: -103.9, distanceMiles: 0.4 + i }))
  );

let nextFile = 1;
export const uploadPhoto = (input: UploadInput) => later({ fileId: nextFile++, photoSlot: input.photoSlot, sizeBytes: Math.floor((input.dataBase64.length * 3) / 4) });
