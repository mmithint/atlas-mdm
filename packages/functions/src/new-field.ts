/**
 * The New field request functions (APP-12; PLAN_3.0/11 section 7; decisions D-81, D-100, D-124 to D-128).
 *
 * Thin, like every function (D-03): check the inputs (types, sizes, a short list of words), find out who is calling from
 * the verified token (runner.ts), run ONE procedure, hand the answer back. Every rule is in the procedures
 * (db/procs/usp_characteristic_request_*.sql, fn_characteristic_*.sql): SAP naming, the class list, the allowed values,
 * "does it already exist?", who may send a returned one again. The caller's e-mail is never taken from the browser.
 * Approving, rejecting and returning use the request functions every request uses (decideRequest); only admins may
 * (50146, D-126).
 *
 * Names and counts only in the log.
 */
import sql from 'mssql';

import { act, invalid, num, on, str, text, whole, word, InputError, MAX_SAFE, type Envelope, type Row } from './runner.js';

// ---------------------------------------------------------------------------
// Words and rows
// ---------------------------------------------------------------------------

export const OBJECT_TYPES = ['EQUIPMENT', 'FLOC'] as const;
export const DATA_TYPES = ['CHAR', 'NUM', 'DATE'] as const;
export const INPUT_TYPES = ['FREE', 'DROPDOWN'] as const;
export const REQUIREMENTS = ['REQUIRED', 'OPTIONAL', 'CONDITIONAL'] as const;

export interface NewFieldClass {
  classCode: string;
  classDescription: string | null;
}

export interface NewFieldMatch {
  /** SAP, ATLAS or REQUEST. */
  source: string;
  /** EXACT or CLOSE. */
  matchKind: string;
  /** The submit refuses it (D-127). */
  isBlocking: boolean;
  name: string;
  description: string | null;
  className: string | null;
  classCount: number | null;
  requestId: number | null;
  requestRef: string | null;
  requestStatus: string | null;
}

export interface NewFieldHeader {
  requestId: number;
  requestRef: string;
  requestStatus: string;
  objectType: string;
  fieldKind: string;
  proposedName: string;
  description: string;
  dataType: string;
  inputType: string;
  unit: string | null;
  requirement: string;
  justification: string;
  notes: string | null;
  sampleData: string | null;
  requestedBy: string | null;
  requestedAtUtc: string | null;
  /** Returned, and the caller may correct it and send it again (D-125). */
  canResend: boolean;
  /** Approved by both stages: "Approved, sent to SAP governance" (D-81). */
  isSentToGovernance: boolean;
}

export interface NewFieldRequestClass {
  classCode: string;
  classDescription: string | null;
  /** Still in SAP's class list. */
  inList: boolean;
}

export type NewFieldFormResult = Envelope & { classes: NewFieldClass[] };
export type NewFieldMatchesResult = Envelope & { matches: NewFieldMatch[] };
export type SubmitNewFieldResult = Envelope & { requestId: number | null; requestRef: string | null; outcome: string | null };
export type NewFieldResult = Envelope & { header: NewFieldHeader | null; classes: NewFieldRequestClass[]; values: string[] };

// ---------------------------------------------------------------------------
// Input helpers
// ---------------------------------------------------------------------------

const NAME = /^[A-Za-z0-9_]{1,30}$/;

/** A JSON list of strings: at most `count` entries of at most `each` characters. */
function stringList(label: string, value: unknown, count: number, each: number, required: boolean): string {
  const v = text(label, value, 20_000, required);
  if (v === '') return '';
  let parsed: unknown;
  try {
    parsed = JSON.parse(v);
  } catch {
    throw new InputError(`${label} is not valid JSON.`);
  }
  if (!Array.isArray(parsed)) throw new InputError(`${label} must be a list.`);
  if (parsed.length > count) throw new InputError(`${label} has more than ${count} entries.`);
  for (const e of parsed) {
    if (typeof e !== 'string') throw new InputError(`${label} must list texts.`);
    if (e.trim().length > each) throw new InputError(`${label}: "${e.trim().slice(0, 20)}…" is longer than ${each} characters.`);
  }
  return v;
}

const sets = (r: { recordsets?: unknown }): Row[][] => (r.recordsets ?? []) as Row[][];
const orNull = (v: string): string | null => (v === '' ? null : v);

// ---------------------------------------------------------------------------
// Reads
// ---------------------------------------------------------------------------

export async function runNewFieldForm(objectType: string, accessToken: string | null | undefined, getSqlToken: () => string): Promise<NewFieldFormResult> {
  const started = performance.now();
  let obj: string;
  try {
    obj = word('The object type', objectType, OBJECT_TYPES);
  } catch (err) {
    return invalid(err, started, { classes: [] as NewFieldClass[] });
  }
  return act('getNewFieldForm', 'read SAP class list', accessToken, getSqlToken, { classes: [] as NewFieldClass[] }, async (pool) => {
    const r = await pool.request().input('object_type', sql.NVarChar(10), obj).execute<Row>('app.usp_characteristic_request_form');
    return {
      classes: (r.recordset ?? []).map((c) => ({ classCode: str(c['class_code']) ?? '', classDescription: str(c['class_description']) })),
    };
  });
}

export async function runNewFieldMatches(
  input: { name: string; excludeRequestId: number },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<NewFieldMatchesResult> {
  const started = performance.now();
  let c: { name: string; exclude: number };
  try {
    c = { name: text('The name', input.name, 30, true), exclude: whole('The request', input.excludeRequestId, 0, MAX_SAFE) };
  } catch (err) {
    return invalid(err, started, { matches: [] as NewFieldMatch[] });
  }
  return act('checkNewFieldName', 'look for existing fields', accessToken, getSqlToken, { matches: [] as NewFieldMatch[] }, async (pool) => {
    const r = await pool
      .request()
      .input('name', sql.NVarChar(30), c.name)
      .input('exclude_request_id', sql.BigInt, c.exclude === 0 ? null : c.exclude)
      .execute<Row>('app.usp_characteristic_request_matches');
    return {
      matches: (r.recordset ?? []).map((m) => ({
        source: str(m['source']) ?? '',
        matchKind: str(m['match_kind']) ?? '',
        isBlocking: on(m['is_blocking']),
        name: str(m['name']) ?? '',
        description: str(m['description']),
        className: str(m['class_name']),
        classCount: num(m['class_count']),
        requestId: num(m['request_id']),
        requestRef: str(m['request_ref']),
        requestStatus: str(m['request_status']),
      })),
    };
  });
}

export async function runNewField(requestId: number, accessToken: string | null | undefined, getSqlToken: () => string): Promise<NewFieldResult> {
  const started = performance.now();
  const empty = { header: null as NewFieldHeader | null, classes: [] as NewFieldRequestClass[], values: [] as string[] };
  let id: number;
  try {
    id = whole('The request', requestId, 1, MAX_SAFE);
  } catch (err) {
    return invalid(err, started, empty);
  }
  return act('getNewField', 'read the new field request', accessToken, getSqlToken, empty, async (pool, email) => {
    const s = sets(
      await pool.request().input('request_id', sql.BigInt, id).input('actor_email', sql.NVarChar(256), email).execute<Row>('app.usp_characteristic_request_read')
    );
    const h = s[0]?.[0];
    return {
      header: h
        ? {
            requestId: num(h['request_id']) ?? id,
            requestRef: str(h['request_ref']) ?? '',
            requestStatus: str(h['request_status']) ?? '',
            objectType: str(h['object_type']) ?? '',
            fieldKind: str(h['field_kind']) ?? 'CHARACTERISTIC',
            proposedName: str(h['proposed_name']) ?? '',
            description: str(h['description']) ?? '',
            dataType: str(h['data_type']) ?? '',
            inputType: str(h['input_type']) ?? '',
            unit: str(h['unit']),
            requirement: str(h['requirement']) ?? '',
            justification: str(h['justification']) ?? '',
            notes: str(h['notes']),
            sampleData: str(h['sample_data']),
            requestedBy: str(h['requested_by']),
            requestedAtUtc: str(h['requested_at_utc']),
            canResend: on(h['can_resend']),
            isSentToGovernance: on(h['is_sent_to_governance']),
          }
        : null,
      classes: h
        ? (s[1] ?? []).map((k) => ({ classCode: str(k['class_code']) ?? '', classDescription: str(k['class_description']), inList: on(k['in_list']) }))
        : [],
      values: h ? (s[2] ?? []).map((v) => str(v['allowed_value']) ?? '') : [],
    };
  });
}

// ---------------------------------------------------------------------------
// Write
// ---------------------------------------------------------------------------

export interface SubmitNewFieldInput {
  objectType: string;
  proposedName: string;
  description: string;
  dataType: string;
  inputType: string;
  unit: string;
  requirement: string;
  justification: string;
  notes: string;
  sampleData: string;
  /** JSON list of class codes. */
  classesJson: string;
  /** JSON list of allowed values in order ('' or '[]' for free entry). */
  valuesJson: string;
  /** 0 = a new request; else the returned request sent again (D-125). */
  requestId: number;
}

const EMPTY_SUBMIT = { requestId: null as number | null, requestRef: null as string | null, outcome: null as string | null };

export async function runSubmitNewField(input: SubmitNewFieldInput, accessToken: string | null | undefined, getSqlToken: () => string): Promise<SubmitNewFieldResult> {
  const started = performance.now();
  let c: {
    obj: string; name: string; desc: string; dt: string; it: string; unit: string; rq: string; just: string; notes: string; sample: string;
    classes: string; values: string; req: number;
  };
  try {
    const name = text('The characteristic name', input.proposedName, 30, true);
    if (!NAME.test(name)) throw new InputError('The characteristic name may hold only letters, digits and the underscore (SAP naming).');
    c = {
      obj: word('The object type', input.objectType, OBJECT_TYPES),
      name: name.toUpperCase(),
      desc: text('The description', input.description, 400, true),
      dt: word('The data type', input.dataType, DATA_TYPES),
      it: word('The input type', input.inputType, INPUT_TYPES),
      unit: text('The unit of measure', input.unit, 20),
      rq: word('The requirement', input.requirement, REQUIREMENTS),
      just: text('The justification', input.justification, 1000, true),
      notes: text('The notes', input.notes, 1000),
      sample: text('The sample data', input.sampleData, 400),
      classes: stringList('The classes', input.classesJson, 200, 18, true),
      values: stringList('The allowed values', input.valuesJson, 200, 70, false),
      req: whole('The request', input.requestId, 0, MAX_SAFE),
    };
  } catch (err) {
    return invalid(err, started, { ...EMPTY_SUBMIT });
  }
  return act('submitNewField', 'send the new field request', accessToken, getSqlToken, { ...EMPTY_SUBMIT }, async (pool, email) => {
    const r = await pool
      .request()
      .input('submitted_by', sql.NVarChar(256), email)
      .input('object_type', sql.NVarChar(20), c.obj)
      .input('proposed_name', sql.NVarChar(100), c.name)
      .input('description', sql.NVarChar(1000), c.desc)
      .input('data_type', sql.NVarChar(20), c.dt)
      .input('input_type', sql.NVarChar(20), c.it)
      .input('unit', sql.NVarChar(100), orNull(c.unit))
      .input('requirement', sql.NVarChar(20), c.rq)
      .input('justification', sql.NVarChar(2000), c.just)
      .input('notes', sql.NVarChar(2000), orNull(c.notes))
      .input('sample_data', sql.NVarChar(1000), orNull(c.sample))
      .input('classes_json', sql.NVarChar(sql.MAX), c.classes)
      .input('values_json', sql.NVarChar(sql.MAX), orNull(c.values))
      .input('request_id', sql.BigInt, c.req === 0 ? null : c.req)
      .execute<Row>('app.usp_characteristic_request_submit');
    const row = r.recordset?.[0];
    return { requestId: num(row?.['request_id']), requestRef: str(row?.['request_ref']), outcome: str(row?.['outcome']) };
  });
}
