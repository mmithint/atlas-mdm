/**
 * The New heater request functions (APP-7b; PLAN_3.0/11 section 9; decisions D-85, D-113 to D-120).
 *
 * Thin, like every function (D-03): check the inputs (types, sizes, a short list of words), find out who is calling from
 * the verified token (runner.ts), run ONE procedure, hand the answer back. Every rule is in the procedures
 * (db/procs/usp_new_record_*.sql, fn_new_record_*.sql): which fields exist, what is required, the entry checks, the
 * duplicate refusals, the pre-fill, the route, who may complete "Details for SAP". The caller's e-mail is never taken
 * from the browser. Photos of a new heater use uploadPhoto (field.ts) with the form's visit id.
 *
 * Names and counts only in the log: values, tags and locations can be client data.
 */
import sql from 'mssql';

import { act, invalid, num, on, str, text, whole, word, InputError, MAX_SAFE, type Envelope, type Row } from './runner.js';
import { SEARCH_MODES } from './field.js';

// ---------------------------------------------------------------------------
// Rows
// ---------------------------------------------------------------------------

export interface ParentFloc {
  atlasFlocId: number;
  functionalLocation: string;
  description: string | null;
  primaryFlocClass: string | null;
  profitCenterName: string | null;
  equipmentCount: number;
}

export interface NewRecordParent {
  atlasFlocId: number;
  functionalLocation: string;
  description: string | null;
  profitCenterName: string | null;
  primaryFlocClass: string | null;
  inSap: boolean;
}

export interface NewRecordField {
  fieldCode: string;
  /** IDENTITY, OPTIONAL, ATTRIBUTE or SAP ("Details for SAP"). */
  section: string;
  label: string;
  dataType: string;
  maxLength: number | null;
  decimals: number | null;
  unit: string | null;
  /** CLASS, DOMAIN or NONE (typed). */
  listKind: string;
  domainName: string | null;
  parentFieldCode: string | null;
  isRequiredSubmit: boolean;
  isRequiredFinal: boolean;
  /** FLOC or CLASS when the server pre-fills it; null otherwise. */
  prefillSource: string | null;
  prefillValue: string | null;
  displayOrder: number;
}

export interface NewRecordListValue {
  listKind: string;
  domainName: string | null;
  parentCode: string;
  code: string;
  label: string;
}

export interface NewRecordCandidate {
  /** GOLD (equipment) or REQUEST (an open new heater request). */
  source: string;
  /** TECH_ID, PID_TAG, SERIAL or AT_FLOC. */
  matchOn: string;
  /** Same parent FLOC and the same Tech ID or P&ID tag: the submit refuses it (D-116). */
  isBlocking: boolean;
  atlasEquipmentId: number | null;
  equipmentNumber: string | null;
  equipmentDescription: string | null;
  equipClass: string | null;
  equipmentTagNumber: string | null;
  pidTag: string | null;
  serialNumber: string | null;
  functionalLocation: string | null;
  atlasFlocId: number | null;
  requestId: number | null;
  requestRef: string | null;
  requestStatus: string | null;
}

export interface NewRecordHeader {
  requestId: number;
  requestRef: string;
  requestStatus: string;
  parentAtlasFlocId: number | null;
  functionalLocation: string | null;
  flocDescription: string | null;
  profitCenterName: string | null;
  equipClass: string | null;
  /** FIELD_MAP (the data engineer's required-on-create columns) or FALLBACK (D-113). */
  requiredSource: string | null;
  missingCount: number;
  canComplete: boolean;
  atlasEquipmentId: number | null;
}

export interface NewRecordValue {
  fieldCode: string;
  section: string;
  label: string;
  dataType: string;
  maxLength: number | null;
  unit: string | null;
  listKind: string;
  domainName: string | null;
  parentFieldCode: string | null;
  isRequiredFinal: boolean;
  prefillSource: string | null;
  value: string | null;
  isMissing: boolean;
  updatedBy: string | null;
  updatedAtUtc: string | null;
}

// ---------------------------------------------------------------------------
// Answers
// ---------------------------------------------------------------------------

export type ParentSearchResult = Envelope & { flocs: ParentFloc[] };
export type NewRecordFormResult = Envelope & { parent: NewRecordParent | null; fields: NewRecordField[]; lists: NewRecordListValue[] };
export type NewRecordCandidatesResult = Envelope & { candidates: NewRecordCandidate[] };
export type SubmitNewRecordResult = Envelope & {
  requestId: number | null;
  requestRef: string | null;
  /** CREATED, RESUBMITTED, or EXISTING (the same form sent again). */
  outcome: string | null;
  responsibleGroup: string | null;
  accountableGroup: string | null;
};
export type NewRecordResult = Envelope & { header: NewRecordHeader | null; values: NewRecordValue[] };
export type CompleteNewRecordResult = Envelope & { changedCount: number; missingCount: number };

// ---------------------------------------------------------------------------
// Input helpers
// ---------------------------------------------------------------------------

export const NEW_RECORD_FORM_VERSION = 'NH-1';
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const STATUSES = ['PENDING_RESPONSIBLE', 'PENDING_ACCOUNTABLE'] as const;

function optionalUuid(label: string, value: unknown): string | null {
  const v = text(label, value, 36);
  if (v === '') return null;
  if (!UUID.test(v)) throw new InputError(`${label} is not a valid id.`);
  return v.toLowerCase();
}

/** A JSON list of {field_code, value}; at most `max` characters and 80 entries. */
function valuesList(label: string, value: unknown, max: number): string {
  const v = text(label, value, max, true);
  let parsed: unknown;
  try {
    parsed = JSON.parse(v);
  } catch {
    throw new InputError(`${label} is not valid JSON.`);
  }
  if (!Array.isArray(parsed)) throw new InputError(`${label} must be a list.`);
  if (parsed.length > 80) throw new InputError(`${label} has too many fields.`);
  for (const e of parsed) {
    if (typeof e !== 'object' || e === null || typeof (e as Record<string, unknown>)['field_code'] !== 'string') {
      throw new InputError(`${label} must list {field_code, value} pairs.`);
    }
  }
  return v;
}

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

const sets = (r: { recordsets?: unknown }): Row[][] => (r.recordsets ?? []) as Row[][];
const orNull = (v: string): string | null => (v === '' ? null : v);

// ---------------------------------------------------------------------------
// Reads
// ---------------------------------------------------------------------------

export async function runSearchParentFloc(q: string, accessToken: string | null | undefined, getSqlToken: () => string): Promise<ParentSearchResult> {
  const started = performance.now();
  let t: string;
  try {
    t = text('The search text', q, 100, true);
    if (t.length < 2) throw new InputError('Type at least 2 characters of the FLOC code or description.');
  } catch (err) {
    return invalid(err, started, { flocs: [] as ParentFloc[] });
  }
  return act('searchParentFloc', 'search the functional locations', accessToken, getSqlToken, { flocs: [] as ParentFloc[] }, async (pool) => {
    const r = await pool.request().input('q', sql.NVarChar(100), t).input('top', sql.Int, 25).execute<Row>('app.usp_new_record_parent_search');
    return {
      flocs: (r.recordset ?? []).map((f) => ({
        atlasFlocId: num(f['atlas_floc_id']) ?? 0,
        functionalLocation: str(f['functional_location']) ?? '',
        description: str(f['description']),
        primaryFlocClass: str(f['primary_floc_class']),
        profitCenterName: str(f['profit_center_name']),
        equipmentCount: num(f['equipment_count']) ?? 0,
      })),
    };
  });
}

export async function runNewRecordForm(
  input: { parentAtlasFlocId: number; equipClass: string },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<NewRecordFormResult> {
  const started = performance.now();
  const empty = { parent: null as NewRecordParent | null, fields: [] as NewRecordField[], lists: [] as NewRecordListValue[] };
  let floc: number, cls: string;
  try {
    floc = whole('The parent location', input.parentAtlasFlocId, 0, MAX_SAFE);
    cls = text('The equipment class', input.equipClass, 20);
  } catch (err) {
    return invalid(err, started, empty);
  }
  return act('getNewRecordForm', 'read the new heater form', accessToken, getSqlToken, empty, async (pool) => {
    const s = sets(
      await pool
        .request()
        .input('parent_atlas_floc_id', sql.Int, floc === 0 ? null : floc)
        .input('equip_class', sql.NVarChar(20), orNull(cls))
        .execute<Row>('app.usp_new_record_form')
    );
    const p = s[0]?.[0];
    return {
      parent: p
        ? {
            atlasFlocId: num(p['atlas_floc_id']) ?? floc,
            functionalLocation: str(p['functional_location']) ?? '',
            description: str(p['description']),
            profitCenterName: str(p['profit_center_name']),
            primaryFlocClass: str(p['primary_floc_class']),
            inSap: on(p['in_sap']),
          }
        : null,
      fields: (s[1] ?? []).map((f) => ({
        fieldCode: str(f['field_code']) ?? '',
        section: str(f['section']) ?? 'OPTIONAL',
        label: str(f['label']) ?? str(f['field_code']) ?? '',
        dataType: str(f['data_type']) ?? 'TEXT',
        maxLength: num(f['max_length']),
        decimals: num(f['decimals']),
        unit: str(f['unit']),
        listKind: str(f['list_kind']) ?? 'NONE',
        domainName: str(f['domain_name']),
        parentFieldCode: str(f['parent_field_code']),
        isRequiredSubmit: on(f['is_required_submit']),
        isRequiredFinal: on(f['is_required_final']),
        prefillSource: str(f['prefill_source']),
        prefillValue: str(f['prefill_value']),
        displayOrder: num(f['display_order']) ?? 0,
      })),
      lists: (s[2] ?? []).map((v) => ({
        listKind: str(v['list_kind']) ?? '',
        domainName: str(v['domain_name']),
        parentCode: str(v['parent_code']) ?? '',
        code: str(v['code']) ?? '',
        label: str(v['label']) ?? str(v['code']) ?? '',
      })),
    };
  });
}

export async function runNewRecordCandidates(
  input: { parentAtlasFlocId: number; pidTag: string; techId: string; serial: string; includeAtFloc: number; excludeRequestId: number },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<NewRecordCandidatesResult> {
  const started = performance.now();
  let c: { floc: number; pid: string; tech: string; serial: string; atFloc: number; exclude: number };
  try {
    c = {
      floc: whole('The parent location', input.parentAtlasFlocId, 0, MAX_SAFE),
      pid: text('The P&ID tag', input.pidTag, 60),
      tech: text('The Tech ID', input.techId, 25),
      serial: text('The serial number', input.serial, 30),
      atFloc: whole('Show the equipment at the location', input.includeAtFloc, 0, 1),
      exclude: whole('The request', input.excludeRequestId, 0, MAX_SAFE),
    };
  } catch (err) {
    return invalid(err, started, { candidates: [] as NewRecordCandidate[] });
  }
  return act('findNewRecordCandidates', 'look for existing equipment', accessToken, getSqlToken, { candidates: [] as NewRecordCandidate[] }, async (pool) => {
    const r = await pool
      .request()
      .input('parent_atlas_floc_id', sql.Int, c.floc === 0 ? null : c.floc)
      .input('pid_tag', sql.NVarChar(60), orNull(c.pid))
      .input('tech_id', sql.NVarChar(25), orNull(c.tech))
      .input('serial', sql.NVarChar(30), orNull(c.serial))
      .input('include_at_floc', sql.Bit, c.atFloc)
      .input('exclude_request_id', sql.BigInt, c.exclude === 0 ? null : c.exclude)
      .execute<Row>('app.usp_new_record_candidates');
    return {
      candidates: (r.recordset ?? []).map((x) => ({
        source: str(x['source']) ?? '',
        matchOn: str(x['match_on']) ?? '',
        isBlocking: on(x['is_blocking']),
        atlasEquipmentId: num(x['atlas_equipment_id']),
        equipmentNumber: str(x['equipment_number']),
        equipmentDescription: str(x['equipment_description']),
        equipClass: str(x['equip_class']),
        equipmentTagNumber: str(x['equipment_tag_number']),
        pidTag: str(x['pid_tag']),
        serialNumber: str(x['serial_number']),
        functionalLocation: str(x['functional_location']),
        atlasFlocId: num(x['atlas_floc_id']),
        requestId: num(x['request_id']),
        requestRef: str(x['request_ref']),
        requestStatus: str(x['request_status']),
      })),
    };
  });
}

export async function runNewRecord(requestId: number, accessToken: string | null | undefined, getSqlToken: () => string): Promise<NewRecordResult> {
  const started = performance.now();
  const empty = { header: null as NewRecordHeader | null, values: [] as NewRecordValue[] };
  let id: number;
  try {
    id = whole('The request', requestId, 1, MAX_SAFE);
  } catch (err) {
    return invalid(err, started, empty);
  }
  return act('getNewRecord', 'read the new heater request', accessToken, getSqlToken, empty, async (pool, email) => {
    const s = sets(await pool.request().input('request_id', sql.BigInt, id).input('actor_email', sql.NVarChar(256), email).execute<Row>('app.usp_new_record_read'));
    const h = s[0]?.[0];
    return {
      header: h
        ? {
            requestId: num(h['request_id']) ?? id,
            requestRef: str(h['request_ref']) ?? '',
            requestStatus: str(h['request_status']) ?? '',
            parentAtlasFlocId: num(h['parent_atlas_floc_id']),
            functionalLocation: str(h['functional_location']),
            flocDescription: str(h['floc_description']),
            profitCenterName: str(h['profit_center_name']),
            equipClass: str(h['equip_class']),
            requiredSource: str(h['required_source']),
            missingCount: num(h['missing_count']) ?? 0,
            canComplete: on(h['can_complete']),
            atlasEquipmentId: num(h['atlas_equipment_id']),
          }
        : null,
      values: (s[1] ?? []).map((v) => ({
        fieldCode: str(v['field_code']) ?? '',
        section: str(v['section']) ?? '',
        label: str(v['label']) ?? '',
        dataType: str(v['data_type']) ?? 'TEXT',
        maxLength: num(v['max_length']),
        unit: str(v['unit']),
        listKind: str(v['list_kind']) ?? 'NONE',
        domainName: str(v['domain_name']),
        parentFieldCode: str(v['parent_field_code']),
        isRequiredFinal: on(v['is_required_final']),
        prefillSource: str(v['prefill_source']),
        value: str(v['value']),
        isMissing: on(v['is_missing']),
        updatedBy: str(v['updated_by']),
        updatedAtUtc: str(v['updated_at_utc']),
      })),
    };
  });
}

// ---------------------------------------------------------------------------
// Writes
// ---------------------------------------------------------------------------

export interface SubmitNewRecordInput {
  submissionId: string;
  parentAtlasFlocId: number;
  valuesJson: string;
  reason: string;
  comment: string;
  /** '' on the desktop; one of the Field view's four modes inside Field view. */
  searchMode: string;
  businessUnit: string;
  subAsset: string;
  facility: string;
  well: string;
  latitude: string;
  longitude: string;
  deviceEntryUtc: string;
  /** 0 = a new request; else the returned request sent again (D-118). */
  requestId: number;
}

const EMPTY_SUBMIT = {
  requestId: null as number | null,
  requestRef: null as string | null,
  outcome: null as string | null,
  responsibleGroup: null as string | null,
  accountableGroup: null as string | null,
};

export async function runSubmitNewRecord(
  input: SubmitNewRecordInput,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<SubmitNewRecordResult> {
  const started = performance.now();
  let c: {
    id: string | null; floc: number; values: string; reason: string; comment: string; mode: string | null; bu: string; sa: string;
    fac: string; well: string; lat: number | null; lon: number | null; device: Date | null; req: number;
  };
  try {
    const modeText = text('The location mode', input.searchMode, 24);
    c = {
      id: optionalUuid('The form id', input.submissionId),
      floc: whole('The parent location', input.parentAtlasFlocId, 1, MAX_SAFE),
      values: valuesList('The values', input.valuesJson, 40_000),
      reason: text('The reason', input.reason, 400),
      comment: text('The comment', input.comment, 1000),
      mode: modeText === '' ? null : word('The location mode', modeText, SEARCH_MODES),
      bu: text('The business unit', input.businessUnit, 100),
      sa: text('The sub asset', input.subAsset, 100),
      fac: text('The facility', input.facility, 100),
      well: text('The well', input.well, 100),
      lat: optionalCoordinate('The latitude', input.latitude, 90),
      lon: optionalCoordinate('The longitude', input.longitude, 180),
      device: optionalIsoTime('The device time', input.deviceEntryUtc),
      req: whole('The request', input.requestId, 0, MAX_SAFE),
    };
  } catch (err) {
    return invalid(err, started, { ...EMPTY_SUBMIT });
  }
  return act('submitNewRecord', 'send the new heater request', accessToken, getSqlToken, { ...EMPTY_SUBMIT }, async (pool, email) => {
    const r = await pool
      .request()
      .input('submitted_by', sql.NVarChar(256), email)
      .input('parent_atlas_floc_id', sql.Int, c.floc)
      .input('values_json', sql.NVarChar(sql.MAX), c.values)
      .input('reason', sql.NVarChar(400), orNull(c.reason))
      .input('comment', sql.NVarChar(1000), orNull(c.comment))
      .input('submission_id', sql.UniqueIdentifier, c.id)
      .input('search_mode', sql.NVarChar(20), c.mode)
      .input('business_unit', sql.NVarChar(100), orNull(c.bu))
      .input('sub_asset', sql.NVarChar(100), orNull(c.sa))
      .input('facility', sql.NVarChar(100), orNull(c.fac))
      .input('well', sql.NVarChar(100), orNull(c.well))
      .input('latitude', sql.Decimal(9, 6), c.lat)
      .input('longitude', sql.Decimal(9, 6), c.lon)
      .input('device_entry_utc', sql.DateTime2(3), c.device)
      .input('form_version', sql.NVarChar(20), NEW_RECORD_FORM_VERSION)
      .input('request_id', sql.BigInt, c.req === 0 ? null : c.req)
      .execute<Row>('app.usp_new_record_submit');
    const row = r.recordset?.[0];
    return {
      requestId: num(row?.['request_id']),
      requestRef: str(row?.['request_ref']),
      outcome: str(row?.['outcome']),
      responsibleGroup: str(row?.['responsible_group']),
      accountableGroup: str(row?.['accountable_group']),
    };
  });
}

export async function runCompleteNewRecord(
  input: { requestId: number; valuesJson: string; expectedStatus: string; comment: string },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<CompleteNewRecordResult> {
  const started = performance.now();
  const empty = { changedCount: 0, missingCount: 0 };
  let c: { id: number; values: string; status: string; comment: string };
  try {
    c = {
      id: whole('The request', input.requestId, 1, MAX_SAFE),
      values: valuesList('The values', input.valuesJson, 20_000),
      status: word('The status shown', input.expectedStatus, STATUSES),
      comment: text('The comment', input.comment, 1000),
    };
  } catch (err) {
    return invalid(err, started, empty);
  }
  return act('completeNewRecord', 'save the details for SAP', accessToken, getSqlToken, empty, async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('request_id', sql.BigInt, c.id)
      .input('values_json', sql.NVarChar(sql.MAX), c.values)
      .input('expected_status', sql.NVarChar(24), c.status)
      .input('comment', sql.NVarChar(1000), orNull(c.comment))
      .execute<Row>('app.usp_new_record_complete');
    const row = r.recordset?.[0];
    return { changedCount: num(row?.['changed_count']) ?? 0, missingCount: num(row?.['missing_count']) ?? 0 };
  });
}
