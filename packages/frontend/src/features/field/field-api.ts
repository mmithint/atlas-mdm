/**
 * The Field view's calls (APP-7a; PLAN_3.0/11 section 8). Each is one function (packages/functions/src/field.ts), which
 * runs one procedure; every rule is decided there. `unwrapAct` turns a refused or failed answer into an exception
 * carrying the server's own sentence.
 */
import type { AppFunctionsSchema } from '@rayfin-app/functions/types';

import { unwrapAct } from '@/lib/act-answer';
import { getRayfinClient } from '@/lib/rayfin-client';

type Out<K extends keyof AppFunctionsSchema> = AppFunctionsSchema[K]['output'];

export type FieldLocation = Out<'getFieldLocations'>['locations'][number];
export type NearestLocation = Out<'getNearestLocations'>['locations'][number];
export type FieldEquipment = Out<'getFieldEquipment'>['equipment'][number];
export type FieldForm = Out<'getFieldForm'>;
export type FieldFormEquipment = NonNullable<FieldForm['equipment']>;
export type FieldFormField = FieldForm['fields'][number];
export type FieldListValue = Out<'getFieldFormLists'>['values'][number];
export type FieldVisitAnswer = Out<'submitFieldVisit'>;
export type FieldVisit = NonNullable<FieldVisitAnswer['visit']>;
export type FieldVisitRow = FieldVisitAnswer['rows'][number];
export type PhotoRow = Out<'listPhotos'>['photos'][number];
export type EquipmentVerification = Out<'getEquipmentVerification'>;

export type CascadePart = 'BU' | 'SUB_ASSET' | 'FACILITY' | 'WELL';

const fn = async () => (await getRayfinClient()).functions;

export const loadLocations = async (part: CascadePart, bu: string, subAsset: string, all: boolean): Promise<FieldLocation[]> =>
  unwrapAct(await (await fn()).getFieldLocations.invoke({ part, bu, subAsset, all: all ? 1 : 0 })).locations;

export const loadNearest = async (part: 'FACILITY' | 'WELL', latitude: number, longitude: number): Promise<NearestLocation[]> =>
  unwrapAct(await (await fn()).getNearestLocations.invoke({ part, latitude, longitude })).locations;

export const loadEquipmentAt = async (atlasFlocId: number, all: boolean): Promise<FieldEquipment[]> =>
  unwrapAct(await (await fn()).getFieldEquipment.invoke({ atlasFlocId, all: all ? 1 : 0 })).equipment;

export const loadForm = async (atlasEquipmentId: number): Promise<FieldForm> => unwrapAct(await (await fn()).getFieldForm.invoke({ atlasEquipmentId }));

export const loadFormLists = async (): Promise<FieldListValue[]> => unwrapAct(await (await fn()).getFieldFormLists.invoke()).values;

export interface SubmitVisitInput {
  submissionId: string;
  atlasEquipmentId: number;
  onSite: 'YES' | 'NO';
  searchMode: string;
  businessUnit: string;
  subAsset: string;
  facility: string;
  well: string;
  finalParentAtlasFlocId: number;
  latitude: string;
  longitude: string;
  deviceEntryUtc: string;
  marksJson: string;
  valuesJson: string;
}

export const submitVisit = async (input: SubmitVisitInput): Promise<FieldVisitAnswer> => unwrapAct(await (await fn()).submitFieldVisit.invoke(input));

export const loadVisit = async (submissionId: string): Promise<FieldVisitAnswer> => unwrapAct(await (await fn()).getFieldSubmission.invoke({ submissionId }));

export const loadVerification = async (atlasEquipmentId: number): Promise<EquipmentVerification> =>
  unwrapAct(await (await fn()).getEquipmentVerification.invoke({ atlasEquipmentId }));

export const loadPhotos = async (target: { atlasEquipmentId?: number; requestId?: number }): Promise<PhotoRow[]> =>
  unwrapAct(await (await fn()).listPhotos.invoke({ atlasEquipmentId: target.atlasEquipmentId ?? 0, requestId: target.requestId ?? 0 })).photos;

export interface UploadInput {
  submissionId: string;
  photoSlot: string;
  fileName: string;
  contentType: string;
  dataBase64: string;
  capturedAtUtc: string;
}

export const uploadPhoto = async (input: UploadInput) => unwrapAct(await (await fn()).uploadPhoto.invoke(input));

/** One photo as a data URL the browser can show. */
export async function loadPhotoUrl(fileId: number): Promise<string> {
  const a = unwrapAct(await (await fn()).getPhoto.invoke({ fileId }));
  return `data:${a.contentType ?? 'image/jpeg'};base64,${a.dataBase64 ?? ''}`;
}
