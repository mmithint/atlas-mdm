/**
 * The New heater form's pure logic (APP-7b; PLAN_3.0/11 section 9). The server decides everything again
 * (app.usp_new_record_submit, app.fn_new_record_problem); these functions only let the screen say early what is missing.
 */
export type Values = Readonly<Record<string, string>>;

/** The fields the screen needs to know (a subset of the server's field rows). */
export interface FieldShape {
  fieldCode: string;
  section: string;
  label: string;
  dataType: string;
  maxLength: number | null;
  listKind: string;
  domainName: string | null;
  parentFieldCode: string | null;
  isRequiredFinal: boolean;
  prefillValue?: string | null;
}

export interface ListShape {
  listKind: string;
  domainName: string | null;
  parentCode: string;
  code: string;
  label: string;
}

export const CLASS = 'EQUIP_CLASS';
export const DESCRIPTION = 'EQUIPMENT_DESCRIPTION';
export const PID_TAG = 'PID_TAG';
export const TECH_ID = 'EQUIPMENT_TAG_NUMBER';
export const SERIAL = 'SERIAL_NUMBER';

export const SECTIONS: readonly { id: string; title: string; hint: string }[] = [
  { id: 'IDENTITY', title: 'The heater', hint: 'Required: the class, a description, and the P&ID tag or the Tech ID.' },
  { id: 'OPTIONAL', title: 'Nameplate details', hint: 'Optional. Fill in what you can read.' },
  { id: 'ATTRIBUTE', title: 'Heater attributes', hint: 'Optional.' },
  {
    id: 'SAP',
    title: 'Details for SAP',
    hint: 'Optional when you send. An approver completes these before the final approval. Some are filled in from the location and the class.',
  },
];

const v = (values: Values, code: string): string => (values[code] ?? '').trim();

/** The values the form starts with: what the server pre-fills, over what the person already typed. */
export function withPrefill(fields: readonly FieldShape[], values: Values, touched: ReadonlySet<string>): Record<string, string> {
  const next: Record<string, string> = { ...values };
  for (const f of fields) {
    if (touched.has(f.fieldCode)) continue;
    const p = (f.prefillValue ?? '').trim();
    if (p !== '') next[f.fieldCode] = p;
  }
  return next;
}

/** The options of a list field, under its parent's current value (object type under category). */
export function optionsFor(field: FieldShape, lists: readonly ListShape[], values: Values): ListShape[] {
  if (field.listKind === 'CLASS') return lists.filter((l) => l.listKind === 'CLASS');
  if (field.listKind !== 'DOMAIN') return [];
  const parent = field.parentFieldCode ? v(values, field.parentFieldCode) : '';
  return lists.filter((l) => l.listKind === 'DOMAIN' && l.domainName === field.domainName && l.parentCode === parent);
}

/** What one value breaks, in the server's words where they are the same (lengths, numbers, dates). */
export function fieldProblem(field: FieldShape, raw: string): string | null {
  const value = raw.trim();
  if (value === '') return null;
  if (field.maxLength !== null && field.dataType !== 'DATE' && value.length > field.maxLength) {
    return `At most ${field.maxLength} characters.`;
  }
  if (field.dataType === 'DECIMAL' && !/^-?(\d+\.?\d*|\.\d+)$/.test(value)) return 'Must be a number.';
  if (field.dataType === 'INTEGER' && !/^-?\d+$/.test(value)) return 'Must be a whole number.';
  if (field.dataType === 'DATE') {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(value) || Number.isNaN(new Date(`${value}T00:00:00Z`).getTime())) return 'Write the date as yyyy-mm-dd.';
  }
  return null;
}

/** Problems that stop the submit (NEW-03), by field code; '_TAG' when neither tag is given. */
export function submitProblems(fields: readonly FieldShape[], values: Values, hasParent: boolean): Record<string, string> {
  const out: Record<string, string> = {};
  if (!hasParent) out['_PARENT'] = 'Choose the parent functional location.';
  if (v(values, CLASS) === '') out[CLASS] = 'Choose the equipment class.';
  if (v(values, DESCRIPTION) === '') out[DESCRIPTION] = 'Enter a description.';
  if (v(values, PID_TAG) === '' && v(values, TECH_ID) === '') out['_TAG'] = 'Enter the P&ID tag or the Tech ID (at least one).';
  for (const f of fields) {
    const p = fieldProblem(f, values[f.fieldCode] ?? '');
    if (p !== null) out[f.fieldCode] = p;
  }
  return out;
}

/** The list the server takes: every non-blank value of a known field. */
export function valuesJson(fields: readonly FieldShape[], values: Values): string {
  const known = new Set(fields.map((f) => f.fieldCode));
  return JSON.stringify(
    Object.entries(values)
      .filter(([code, value]) => known.has(code) && value.trim() !== '')
      .map(([code, value]) => ({ field_code: code, value: value.trim() }))
  );
}

/** "Details for SAP" required before the final approval and still empty (NEW-05). */
export function missingLabels(fields: readonly FieldShape[], values: Values): string[] {
  return fields.filter((f) => f.isRequiredFinal && v(values, f.fieldCode) === '').map((f) => f.label);
}

/** The changed values of an approver's edit (a blank value clears the field). */
export function changesJson(before: Values, after: Values, codes: readonly string[]): string | null {
  const changed = codes.filter((c) => v(before, c) !== v(after, c)).map((c) => ({ field_code: c, value: v(after, c) }));
  return changed.length === 0 ? null : JSON.stringify(changed);
}

/** A readable line for a candidate (no values beyond what the person typed and the record shows). */
export function candidateLine(c: {
  equipmentNumber: string | null;
  equipmentTagNumber: string | null;
  pidTag: string | null;
  equipmentDescription: string | null;
  equipClass: string | null;
  functionalLocation: string | null;
  requestRef: string | null;
}): string {
  return [c.requestRef, c.equipmentNumber, c.equipmentTagNumber, c.pidTag, c.equipmentDescription, c.equipClass, c.functionalLocation]
    .filter((x): x is string => x !== null && x !== '')
    .join(' · ');
}

export const MATCH_TEXT: Readonly<Record<string, string>> = {
  TECH_ID: 'same Tech ID',
  PID_TAG: 'same P&ID tag',
  SERIAL: 'same serial number',
  AT_FLOC: 'at this location',
};
