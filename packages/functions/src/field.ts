/**
 * The Field view functions (APP-7a; PLAN_3.0/11 section 8; decisions D-82, D-84, D-107 to D-111).
 *
 * Thin, like every function (D-03): check the inputs (types, sizes, a short list of words), find out who is calling
 * from the verified token (runner.ts), run ONE procedure, hand the answer back. Every rule is in the procedures
 * (db/procs/usp_field_*.sql, usp_file_*.sql, usp_equipment_verification.sql). The caller's e-mail is never taken from
 * the browser.
 *
 * Photos (D-110): uploadPhoto writes the file to the lakehouse Files area through OneLake (onelake.ts) and then
 * registers it with app.usp_file_register, the one procedure; if the registration is refused, the file just written is
 * deleted again. getPhoto asks app.usp_file_get where a photo is and reads it back; the browser never gets a storage URL.
 * Two calls in one function (storage, then SQL) is the one place this phase goes beyond "one procedure": the file write
 * is not a business rule, and the procedure still decides whether the photo is accepted.
 *
 * Names and counts only in the log: values, e-mails and locations can be client data.
 */
import sql from 'mssql';
import type { ConnectionPool } from 'mssql';

import { OneLakeError, oneLakeDelete, oneLakeRead, oneLakeWrite } from './onelake.js';
import {
  act,
  invalid,
  num,
  on,
  str,
  text,
  whole,
  word,
  InputError,
  MAX_SAFE,
  type Envelope,
  type Row,
} from './runner.js';

// ---------------------------------------------------------------------------
// Rows
// ---------------------------------------------------------------------------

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

export interface FieldEquipment {
  atlasEquipmentId: number;
  equipmentNumber: string | null;
  equipmentTagNumber: string | null;
  equipmentDescription: string | null;
  primaryEquipClass: string | null;
  manufacturer: string | null;
  functionalLocation: string | null;
  atlasFlocId: number | null;
  inHeaterPopulation: boolean;
  verificationPct: number | null;
}

export interface FieldFormEquipment {
  atlasEquipmentId: number;
  equipmentNumber: string | null;
  equipmentTagNumber: string | null;
  equipmentDescription: string | null;
  functionalLocation: string | null;
  atlasFlocId: number | null;
  primaryEquipClass: string | null;
  primaryFlocClass: string | null;
  inHeaterPopulation: boolean;
  verificationPct: number | null;
  canSubmit: boolean;
  blockedReason: string | null;
}

export interface FieldFormField {
  fieldCode: string;
  formLabel: string;
  /** CHECKED (the nine checks) or ATTRIBUTE (the eight inputs). */
  formSection: string;
  entityType: string;
  dataType: string;
  maxLength: number | null;
  unit: string | null;
  allowsDoesNotExist: boolean;
  /** Which list of getFieldFormLists the correction uses, or NONE (typed). */
  listKind: string;
  currentValue: string | null;
  currentLabel: string | null;
  isOffered: boolean;
  openRequestRef: string | null;
  displayOrder: number;
}

export interface FieldListValue {
  listKind: string;
  code: string;
  label: string;
}

export interface FieldVisit {
  submissionId: string;
  atlasEquipmentId: number | null;
  equipmentNumber: string | null;
  equipmentTagNumber: string | null;
  equipmentDescription: string | null;
  onSite: string | null;
  searchMode: string | null;
  finalParentLocation: string | null;
  businessUnit: string | null;
  subAsset: string | null;
  facility: string | null;
  well: string | null;
  submittedBy: string | null;
  submittedAtUtc: string | null;
  markedVerified: number;
  markedCorrection: number;
  markedNotVerified: number;
  valuesEntered: number;
  requestsCreated: number;
  requestsLinked: number;
}

export interface FieldVisitRow {
  fieldCode: string;
  formLabel: string | null;
  formSection: string | null;
  mark: string;
  valueShown: string | null;
  observedValue: string | null;
  requestId: number | null;
  requestRef: string | null;
  requestOutcome: string | null;
  requestStatus: string | null;
}

export interface PhotoRow {
  fileId: number;
  photoSlot: string | null;
  fileName: string;
  contentType: string;
  sizeBytes: number;
  capturedAtUtc: string | null;
  uploadedAtUtc: string | null;
  uploadedBy: string | null;
  submissionId: string | null;
}

export interface VerificationField {
  fieldCode: string;
  formLabel: string;
  mark: string | null;
  verifiedAtUtc: string | null;
  verifiedBy: string | null;
  requestRef: string | null;
  requestStatus: string | null;
  isCounted: boolean;
}

// ---------------------------------------------------------------------------
// Answers
// ---------------------------------------------------------------------------

export type FieldLocationsResult = Envelope & { locations: FieldLocation[] };
export type NearestLocationsResult = Envelope & { locations: NearestLocation[] };
export type FieldEquipmentResult = Envelope & { equipment: FieldEquipment[] };
export type FieldFormResult = Envelope & { equipment: FieldFormEquipment | null; fields: FieldFormField[] };
export type FieldFormListsResult = Envelope & { values: FieldListValue[] };
export type FieldVisitResult = Envelope & { visit: FieldVisit | null; rows: FieldVisitRow[]; photos: PhotoRow[] };
export type EquipmentVerificationResult = Envelope & {
  keyFieldsTotal: number;
  keyFieldsVerified: number;
  verificationPct: number;
  lastVerifiedAtUtc: string | null;
  visits: number;
  lastVisitAtUtc: string | null;
  fields: VerificationField[];
};
export type PhotoListResult = Envelope & { photos: PhotoRow[] };
export type UploadPhotoResult = Envelope & { fileId: number | null; photoSlot: string | null; sizeBytes: number | null };
export type GetPhotoResult = Envelope & { fileId: number | null; fileName: string | null; contentType: string | null; dataBase64: string | null };

// ---------------------------------------------------------------------------
// Input words and limits
// ---------------------------------------------------------------------------

export const CASCADE_PARTS = ['BU', 'SUB_ASSET', 'FACILITY', 'WELL'] as const;
export const NEAREST_PARTS = ['FACILITY', 'WELL'] as const;
export const ON_SITE = ['YES', 'NO'] as const;
export const SEARCH_MODES = ['MANUAL_FACILITY', 'MANUAL_WELL', 'GEO_FACILITY', 'GEO_WELL'] as const;
export const PHOTO_SLOTS = ['VESSEL_NAMEPLATE', 'BURNER_NAMEPLATES', 'FACILITY_SIGNAGE', 'WIDE_VIEW'] as const;
export const PHOTO_TYPES = ['image/jpeg', 'image/png'] as const;
/** The server's own limit is the setting PHOTO_MAX_BYTES (10 MiB); this only stops an absurd payload early. */
export const PHOTO_MAX_BYTES = 10 * 1024 * 1024;
export const FORM_VERSION = 'FV-1';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const BASE64 = /^[A-Za-z0-9+/]+={0,2}$/;

function uuid(label: string, value: unknown): string {
  const v = text(label, value, 36, true);
  if (!UUID.test(v)) throw new InputError(`${label} is not a valid id.`);
  return v.toLowerCase();
}

/** '' = none; else a number within the range. */
function optionalCoordinate(label: string, value: unknown, limit: number): number | null {
  const v = text(label, value, 20);
  if (v === '') return null;
  const n = Number(v);
  if (!Number.isFinite(n) || Math.abs(n) > limit) throw new InputError(`${label} is not a valid coordinate.`);
  return Math.round(n * 1e6) / 1e6;
}

function optionalIsoTime(label: string, value: unknown): Date | null {
  const v = text(label, value, 40);
  if (v === '') return null;
  const d = new Date(v);
  if (Number.isNaN(d.getTime())) throw new InputError(`${label} is not a date and time.`);
  return d;
}

function jsonArray(label: string, value: unknown, max: number): string {
  const v = text(label, value, max);
  if (v === '') return '[]';
  let parsed: unknown;
  try {
    parsed = JSON.parse(v);
  } catch {
    throw new InputError(`${label} is not valid JSON.`);
  }
  if (!Array.isArray(parsed)) throw new InputError(`${label} must be a list.`);
  return v;
}

const sets = (r: { recordsets?: unknown }): Row[][] => (r.recordsets ?? []) as Row[][];

// ---------------------------------------------------------------------------
// Row readers
// ---------------------------------------------------------------------------

const toLocation = (r: Row): FieldLocation => ({
  code: str(r['code']) ?? '',
  label: str(r['label']) ?? str(r['code']) ?? '',
  atlasFlocId: num(r['atlas_floc_id']),
  primaryFlocClass: str(r['primary_floc_class']),
  heaterCount: num(r['heater_count']) ?? 0,
});

const toPhoto = (r: Row): PhotoRow => ({
  fileId: num(r['file_id']) ?? 0,
  photoSlot: str(r['photo_slot']),
  fileName: str(r['file_name']) ?? '',
  contentType: str(r['content_type']) ?? '',
  sizeBytes: num(r['size_bytes']) ?? 0,
  capturedAtUtc: str(r['captured_at_utc']),
  uploadedAtUtc: str(r['uploaded_at_utc']),
  uploadedBy: str(r['uploaded_by']),
  submissionId: str(r['submission_id'])?.toLowerCase() ?? null,
});

function toVisit(s: Row[][]): { visit: FieldVisit | null; rows: FieldVisitRow[]; photos: PhotoRow[] } {
  const v = s[0]?.[0];
  return {
    visit: v
      ? {
          submissionId: (str(v['submission_id']) ?? '').toLowerCase(),
          atlasEquipmentId: num(v['atlas_equipment_id']),
          equipmentNumber: str(v['equipment_number']),
          equipmentTagNumber: str(v['equipment_tag_number']),
          equipmentDescription: str(v['equipment_description']),
          onSite: str(v['on_site_verified']),
          searchMode: str(v['search_mode']),
          finalParentLocation: str(v['final_parent_location']),
          businessUnit: str(v['business_unit']),
          subAsset: str(v['sub_asset']),
          facility: str(v['facility']),
          well: str(v['well']),
          submittedBy: str(v['submitted_by']),
          submittedAtUtc: str(v['submitted_at_utc']),
          markedVerified: num(v['marked_verified']) ?? 0,
          markedCorrection: num(v['marked_correction']) ?? 0,
          markedNotVerified: num(v['marked_not_verified']) ?? 0,
          valuesEntered: num(v['values_entered']) ?? 0,
          requestsCreated: num(v['requests_created']) ?? 0,
          requestsLinked: num(v['requests_linked']) ?? 0,
        }
      : null,
    rows: (s[1] ?? []).map((r) => ({
      fieldCode: str(r['field_code']) ?? '',
      formLabel: str(r['form_label']),
      formSection: str(r['form_section']),
      mark: str(r['mark']) ?? '',
      valueShown: str(r['value_shown']),
      observedValue: str(r['observed_value']),
      requestId: num(r['request_id']),
      requestRef: str(r['request_ref']),
      requestOutcome: str(r['request_outcome']),
      requestStatus: str(r['request_status']),
    })),
    photos: (s[2] ?? []).map(toPhoto),
  };
}

// ---------------------------------------------------------------------------
// Reads
// ---------------------------------------------------------------------------

export async function runFieldLocations(
  input: { part: string; bu: string; subAsset: string; all: number },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<FieldLocationsResult> {
  const started = performance.now();
  let part: string, bu: string, subAsset: string, all: number;
  try {
    part = word('The location level', input.part, CASCADE_PARTS);
    bu = text('The business unit', input.bu, 40);
    subAsset = text('The sub asset', input.subAsset, 40);
    all = whole('Show all', input.all, 0, 1);
  } catch (err) {
    return invalid(err, started, { locations: [] as FieldLocation[] });
  }
  return act('getFieldLocations', 'read the locations', accessToken, getSqlToken, { locations: [] as FieldLocation[] }, async (pool) => {
    const r = await pool
      .request()
      .input('part', sql.NVarChar(20), part)
      .input('bu', sql.NVarChar(40), bu === '' ? null : bu)
      .input('sub_asset', sql.NVarChar(40), subAsset === '' ? null : subAsset)
      .input('all', sql.Bit, all)
      .execute<Row>('app.usp_field_locations');
    return { locations: (r.recordset ?? []).map(toLocation) };
  });
}

export async function runNearestLocations(
  input: { part: string; latitude: number; longitude: number },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<NearestLocationsResult> {
  const started = performance.now();
  let part: string;
  try {
    part = word('The location level', input.part, NEAREST_PARTS);
    if (typeof input.latitude !== 'number' || !Number.isFinite(input.latitude) || Math.abs(input.latitude) > 90) {
      throw new InputError('The latitude is not valid.');
    }
    if (typeof input.longitude !== 'number' || !Number.isFinite(input.longitude) || Math.abs(input.longitude) > 180) {
      throw new InputError('The longitude is not valid.');
    }
  } catch (err) {
    return invalid(err, started, { locations: [] as NearestLocation[] });
  }
  return act('getNearestLocations', 'read the nearest locations', accessToken, getSqlToken, { locations: [] as NearestLocation[] }, async (pool) => {
    const r = await pool
      .request()
      .input('part', sql.NVarChar(20), part)
      .input('latitude', sql.Decimal(9, 6), Math.round(input.latitude * 1e6) / 1e6)
      .input('longitude', sql.Decimal(9, 6), Math.round(input.longitude * 1e6) / 1e6)
      .execute<Row>('app.usp_field_nearest');
    return {
      locations: (r.recordset ?? []).map((row) => ({
        ...toLocation(row),
        buCode: str(row['bu_code']),
        subAssetCode: str(row['sub_asset_code']),
        latitude: num(row['latitude']),
        longitude: num(row['longitude']),
        distanceMiles: num(row['distance_miles']),
      })),
    };
  });
}

export async function runFieldEquipment(
  input: { atlasFlocId: number; all: number },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<FieldEquipmentResult> {
  const started = performance.now();
  let floc: number, all: number;
  try {
    floc = whole('The location', input.atlasFlocId, 1, MAX_SAFE);
    all = whole('Show all', input.all, 0, 1);
  } catch (err) {
    return invalid(err, started, { equipment: [] as FieldEquipment[] });
  }
  return act('getFieldEquipment', 'read the equipment at the location', accessToken, getSqlToken, { equipment: [] as FieldEquipment[] }, async (pool) => {
    const r = await pool.request().input('atlas_floc_id', sql.Int, floc).input('all', sql.Bit, all).execute<Row>('app.usp_field_equipment');
    return {
      equipment: (r.recordset ?? []).map((e) => ({
        atlasEquipmentId: num(e['atlas_equipment_id']) ?? 0,
        equipmentNumber: str(e['equipment_number']),
        equipmentTagNumber: str(e['equipment_tag_number']),
        equipmentDescription: str(e['equipment_description']),
        primaryEquipClass: str(e['primary_equip_class']),
        manufacturer: str(e['manufacturer']),
        functionalLocation: str(e['functional_location']),
        atlasFlocId: num(e['atlas_floc_id']),
        inHeaterPopulation: on(e['in_heater_population']),
        verificationPct: num(e['verification_pct']),
      })),
    };
  });
}

export async function runFieldForm(
  atlasEquipmentId: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<FieldFormResult> {
  const started = performance.now();
  const empty = { equipment: null as FieldFormEquipment | null, fields: [] as FieldFormField[] };
  let id: number;
  try {
    id = whole('The equipment', atlasEquipmentId, 1, MAX_SAFE);
  } catch (err) {
    return invalid(err, started, empty);
  }
  return act('getFieldForm', 'read the field form', accessToken, getSqlToken, empty, async (pool, email) => {
    const s = sets(await pool.request().input('atlas_equipment_id', sql.Int, id).input('caller', sql.NVarChar(256), email).execute<Row>('app.usp_field_form'));
    const e = s[0]?.[0];
    return {
      equipment: e
        ? {
            atlasEquipmentId: num(e['atlas_equipment_id']) ?? id,
            equipmentNumber: str(e['equipment_number']),
            equipmentTagNumber: str(e['equipment_tag_number']),
            equipmentDescription: str(e['equipment_description']),
            functionalLocation: str(e['functional_location']),
            atlasFlocId: num(e['atlas_floc_id']),
            primaryEquipClass: str(e['primary_equip_class']),
            primaryFlocClass: str(e['primary_floc_class']),
            inHeaterPopulation: on(e['in_heater_population']),
            verificationPct: num(e['verification_pct']),
            canSubmit: on(e['can_submit']),
            blockedReason: str(e['blocked_reason']),
          }
        : null,
      fields: (s[1] ?? []).map((f) => ({
        fieldCode: str(f['field_code']) ?? '',
        formLabel: str(f['form_label']) ?? '',
        formSection: str(f['form_section']) ?? '',
        entityType: str(f['entity_type']) ?? '',
        dataType: str(f['data_type']) ?? 'TEXT',
        maxLength: num(f['max_length']),
        unit: str(f['unit']),
        allowsDoesNotExist: on(f['allows_does_not_exist']),
        listKind: str(f['list_kind']) ?? 'NONE',
        currentValue: str(f['current_value']),
        currentLabel: str(f['current_label']),
        isOffered: on(f['is_offered']),
        openRequestRef: str(f['open_request_ref']),
        displayOrder: num(f['display_order']) ?? 0,
      })),
    };
  });
}

export async function runFieldFormLists(accessToken: string | null | undefined, getSqlToken: () => string): Promise<FieldFormListsResult> {
  return act('getFieldFormLists', 'read the correction lists', accessToken, getSqlToken, { values: [] as FieldListValue[] }, async (pool) => {
    const r = await pool.request().execute<Row>('app.usp_field_form_lists');
    return {
      values: (r.recordset ?? []).map((v) => ({
        listKind: str(v['list_kind']) ?? '',
        code: str(v['code']) ?? '',
        label: str(v['label']) ?? str(v['code']) ?? '',
      })),
    };
  });
}

const EMPTY_VISIT = { visit: null as FieldVisit | null, rows: [] as FieldVisitRow[], photos: [] as PhotoRow[] };

export async function runFieldSubmission(
  submissionId: string,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<FieldVisitResult> {
  const started = performance.now();
  let id: string;
  try {
    id = uuid('The visit', submissionId);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_VISIT });
  }
  return act('getFieldSubmission', 'read the field visit', accessToken, getSqlToken, { ...EMPTY_VISIT }, async (pool, email) =>
    toVisit(sets(await pool.request().input('submission_id', sql.UniqueIdentifier, id).input('caller', sql.NVarChar(256), email).execute<Row>('app.usp_field_submission_read')))
  );
}

export async function runEquipmentVerification(
  atlasEquipmentId: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<EquipmentVerificationResult> {
  const started = performance.now();
  const empty = { keyFieldsTotal: 0, keyFieldsVerified: 0, verificationPct: 0, lastVerifiedAtUtc: null as string | null, visits: 0, lastVisitAtUtc: null as string | null, fields: [] as VerificationField[] };
  let id: number;
  try {
    id = whole('The equipment', atlasEquipmentId, 1, MAX_SAFE);
  } catch (err) {
    return invalid(err, started, empty);
  }
  return act('getEquipmentVerification', 'read the verification', accessToken, getSqlToken, empty, async (pool) => {
    const s = sets(await pool.request().input('atlas_equipment_id', sql.Int, id).execute<Row>('app.usp_equipment_verification'));
    const h = s[0]?.[0] ?? {};
    return {
      keyFieldsTotal: num(h['key_fields_total']) ?? 0,
      keyFieldsVerified: num(h['key_fields_verified']) ?? 0,
      verificationPct: num(h['verification_pct']) ?? 0,
      lastVerifiedAtUtc: str(h['last_verified_at_utc']),
      visits: num(h['visits']) ?? 0,
      lastVisitAtUtc: str(h['last_visit_at_utc']),
      fields: (s[1] ?? []).map((f) => ({
        fieldCode: str(f['field_code']) ?? '',
        formLabel: str(f['form_label']) ?? '',
        mark: str(f['mark']),
        verifiedAtUtc: str(f['verified_at_utc']),
        verifiedBy: str(f['verified_by']),
        requestRef: str(f['request_ref']),
        requestStatus: str(f['request_status']),
        isCounted: on(f['is_counted']),
      })),
    };
  });
}

export async function runListPhotos(
  input: { atlasEquipmentId: number; requestId: number },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<PhotoListResult> {
  const started = performance.now();
  let eq: number, req: number;
  try {
    eq = whole('The equipment', input.atlasEquipmentId, 0, MAX_SAFE);
    req = whole('The request', input.requestId, 0, MAX_SAFE);
    if ((eq === 0) === (req === 0)) throw new InputError('Name the equipment or the request (one of them).');
  } catch (err) {
    return invalid(err, started, { photos: [] as PhotoRow[] });
  }
  return act('listPhotos', 'read the photos', accessToken, getSqlToken, { photos: [] as PhotoRow[] }, async (pool) => {
    const r = await pool
      .request()
      .input('atlas_equipment_id', sql.Int, eq === 0 ? null : eq)
      .input('request_id', sql.BigInt, req === 0 ? null : req)
      .execute<Row>('app.usp_file_list');
    return { photos: (r.recordset ?? []).map(toPhoto) };
  });
}

// ---------------------------------------------------------------------------
// Writes
// ---------------------------------------------------------------------------

export interface SubmitFieldVisitInput {
  submissionId: string;
  atlasEquipmentId: number;
  onSite: string;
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

export async function runSubmitFieldVisit(
  input: SubmitFieldVisitInput,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<FieldVisitResult> {
  const started = performance.now();
  let c: {
    id: string; eq: number; onSite: string; mode: string; bu: string; sa: string; fac: string; well: string; floc: number;
    lat: number | null; lon: number | null; device: Date | null; marks: string; values: string;
  };
  try {
    c = {
      id: uuid('The visit', input.submissionId),
      eq: whole('The equipment', input.atlasEquipmentId, 1, MAX_SAFE),
      onSite: word('Select an Option', input.onSite, ON_SITE),
      mode: word('The location mode', input.searchMode, SEARCH_MODES),
      bu: text('The business unit', input.businessUnit, 100),
      sa: text('The sub asset', input.subAsset, 100),
      fac: text('The facility', input.facility, 100),
      well: text('The well', input.well, 100),
      floc: whole('The Final Parent Location', input.finalParentAtlasFlocId, 1, MAX_SAFE),
      lat: optionalCoordinate('The latitude', input.latitude, 90),
      lon: optionalCoordinate('The longitude', input.longitude, 180),
      device: optionalIsoTime('The device time', input.deviceEntryUtc),
      marks: jsonArray('The checks', input.marksJson, 20_000),
      values: jsonArray('The values', input.valuesJson, 10_000),
    };
  } catch (err) {
    return invalid(err, started, { ...EMPTY_VISIT });
  }
  const orNullText = (v: string): string | null => (v === '' ? null : v);
  return act('submitFieldVisit', 'send the field visit', accessToken, getSqlToken, { ...EMPTY_VISIT }, async (pool, email) =>
    toVisit(
      sets(
        await pool
          .request()
          .input('submitted_by', sql.NVarChar(256), email)
          .input('submission_id', sql.UniqueIdentifier, c.id)
          .input('atlas_equipment_id', sql.Int, c.eq)
          .input('on_site', sql.NVarChar(12), c.onSite)
          .input('search_mode', sql.NVarChar(20), c.mode)
          .input('business_unit', sql.NVarChar(100), orNullText(c.bu))
          .input('sub_asset', sql.NVarChar(100), orNullText(c.sa))
          .input('facility', sql.NVarChar(100), orNullText(c.fac))
          .input('well', sql.NVarChar(100), orNullText(c.well))
          .input('final_parent_atlas_floc_id', sql.Int, c.floc)
          .input('latitude', sql.Decimal(9, 6), c.lat)
          .input('longitude', sql.Decimal(9, 6), c.lon)
          .input('device_entry_utc', sql.DateTime2(3), c.device)
          .input('form_version', sql.NVarChar(20), FORM_VERSION)
          .input('marks_json', sql.NVarChar(sql.MAX), c.marks)
          .input('values_json', sql.NVarChar(sql.MAX), c.values)
          .execute<Row>('app.usp_field_verification_submit')
      )
    )
  );
}

export interface UploadPhotoInput {
  submissionId: string;
  photoSlot: string;
  fileName: string;
  contentType: string;
  dataBase64: string;
  capturedAtUtc: string;
}

const EMPTY_UPLOAD = { fileId: null as number | null, photoSlot: null as string | null, sizeBytes: null as number | null };

/** The file's place: Files/App/images/<visit id>/<slot>-<time>-<random>.<ext> (the procedure checks the folder). */
export function photoPath(submissionId: string, slot: string, contentType: string, now: Date, random: string): string {
  const ext = contentType === 'image/png' ? 'png' : 'jpg';
  const stamp = now.toISOString().replace(/[-:.TZ]/g, '').slice(0, 17);
  return `Files/App/images/${submissionId}/${slot}-${stamp}-${random}.${ext}`;
}

export async function runUploadPhoto(
  input: UploadPhotoInput,
  accessToken: string | null | undefined,
  getSqlToken: () => string,
  getStorageToken: () => string
): Promise<UploadPhotoResult> {
  const started = performance.now();
  let c: { id: string; slot: string; name: string; type: string; bytes: Uint8Array; captured: Date | null };
  try {
    const id = uuid('The visit', input.submissionId);
    const slot = word('The photo slot', input.photoSlot, PHOTO_SLOTS);
    const name = text('The file name', input.fileName, 200) || 'photo';
    const type = text('The file type', input.contentType, 100).toLowerCase();
    if (!(PHOTO_TYPES as readonly string[]).includes(type)) throw new InputError('A photo must be a JPEG or PNG image.');
    if (typeof input.dataBase64 !== 'string' || input.dataBase64.length === 0) throw new InputError('The photo is empty.');
    if (input.dataBase64.length > Math.ceil((PHOTO_MAX_BYTES * 4) / 3) + 4) throw new InputError('The photo is larger than 10 MB.');
    if (!BASE64.test(input.dataBase64)) throw new InputError('The photo could not be read.');
    const bytes = new Uint8Array(Buffer.from(input.dataBase64, 'base64'));
    if (bytes.length === 0) throw new InputError('The photo is empty.');
    c = { id, slot, name, type, bytes, captured: optionalIsoTime('The time taken', input.capturedAtUtc) };
  } catch (err) {
    return invalid(err, started, { ...EMPTY_UPLOAD });
  }

  const path = photoPath(c.id, c.slot, c.type, new Date(), Math.random().toString(36).slice(2, 8));
  let written = false;
  const answer = await act('uploadPhoto', 'save the photo', accessToken, getSqlToken, { ...EMPTY_UPLOAD }, async (pool: ConnectionPool, email) => {
    await oneLakeWrite(getStorageToken, path, c.bytes, c.type);
    written = true;
    const r = await pool
      .request()
      .input('uploaded_by', sql.NVarChar(256), email)
      .input('submission_id', sql.UniqueIdentifier, c.id)
      .input('photo_slot', sql.NVarChar(20), c.slot)
      .input('file_path', sql.NVarChar(400), path)
      .input('file_name', sql.NVarChar(200), c.name)
      .input('content_type', sql.NVarChar(100), c.type)
      .input('size_bytes', sql.BigInt, c.bytes.length)
      .input('captured_at_utc', sql.DateTime2(3), c.captured)
      .execute<Row>('app.usp_file_register');
    const row = r.recordset?.[0];
    return { fileId: num(row?.['file_id']), photoSlot: str(row?.['photo_slot']), sizeBytes: num(row?.['size_bytes']) };
  });
  if (!answer.ok && written) {
    // the file is there but the index refused it: remove it, so no photo exists without its index row
    await oneLakeDelete(getStorageToken, path);
  }
  return answer;
}

export async function runGetPhoto(
  fileId: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string,
  getStorageToken: () => string
): Promise<GetPhotoResult> {
  const started = performance.now();
  const empty = { fileId: null as number | null, fileName: null as string | null, contentType: null as string | null, dataBase64: null as string | null };
  let id: number;
  try {
    id = whole('The photo', fileId, 1, MAX_SAFE);
  } catch (err) {
    return invalid(err, started, empty);
  }
  const answer = await act('getPhoto', 'read the photo', accessToken, getSqlToken, empty, async (pool) => {
    const r = await pool.request().input('file_id', sql.BigInt, id).execute<Row>('app.usp_file_get');
    const row = r.recordset?.[0];
    const path = str(row?.['file_path']);
    if (!path) throw new OneLakeError('The photo has no stored place.', null);
    const bytes = await oneLakeRead(getStorageToken, path);
    return {
      fileId: num(row?.['file_id']),
      fileName: str(row?.['file_name']),
      contentType: str(row?.['content_type']),
      dataBase64: Buffer.from(bytes).toString('base64'),
    };
  });
  return answer;
}
