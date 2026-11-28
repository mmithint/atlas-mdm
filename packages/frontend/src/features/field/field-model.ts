/**
 * The Field view's form state and the checks it shows before sending (APP-7a; PLAN_3.0/11 section 8, FV-01 to FV-14).
 *
 * The screen checks only what helps the person fix a field at once (length, number, a correction that changes
 * nothing). The server checks everything again and decides (app.usp_field_verification_submit, app.fn_value_check);
 * a refusal there names the field.
 */
import type { FieldFormField } from './field-api';

export type Mark = 'VERIFIED_CORRECT' | 'CORRECTION_REQUIRED' | 'DID_NOT_VERIFY';
export type SearchMode = 'MANUAL_FACILITY' | 'MANUAL_WELL' | 'GEO_FACILITY' | 'GEO_WELL';
export type OnSite = 'YES' | 'NO' | 'NEW';

/** Field 1 of the client's form, with its exact labels (02_FIELD_CATALOG, B02 to B05). */
export const SEARCH_MODES: readonly { mode: SearchMode; label: string; place: 'FACILITY' | 'WELL'; geo: boolean }[] = [
  { mode: 'MANUAL_FACILITY', label: 'Manual - Facility', place: 'FACILITY', geo: false },
  { mode: 'MANUAL_WELL', label: 'Manual - Well pad', place: 'WELL', geo: false },
  { mode: 'GEO_FACILITY', label: 'Geolocation - Facility', place: 'FACILITY', geo: true },
  { mode: 'GEO_WELL', label: 'Geolocation - Well pad', place: 'WELL', geo: true },
];

/** Field 9, "Select an Option", the client's three answers (B07 to B09). */
export const PRESENCE: readonly { value: OnSite; label: string }[] = [
  { value: 'YES', label: 'Equipment found in search below & equipment exists on site' },
  { value: 'NO', label: 'Equipment found in search below but does not exist on site' },
  { value: 'NEW', label: 'Equipment not found in search below, but exists on site' },
];

export const MARKS: readonly { mark: Mark; label: string }[] = [
  { mark: 'VERIFIED_CORRECT', label: 'Verified Correct' },
  { mark: 'CORRECTION_REQUIRED', label: 'Correction Required' },
  { mark: 'DID_NOT_VERIFY', label: 'Did Not Verify' },
];

/** The four photo slots (fields 50 to 53) and whether the demo "read details" panel sits on them (FV-13). */
export const PHOTO_SLOTS: readonly { slot: string; label: string; nameplate: boolean }[] = [
  { slot: 'VESSEL_NAMEPLATE', label: 'Vessel Nameplate', nameplate: true },
  { slot: 'BURNER_NAMEPLATES', label: 'Burner Nameplate(s)', nameplate: true },
  { slot: 'FACILITY_SIGNAGE', label: 'Facility Signage', nameplate: false },
  { slot: 'WIDE_VIEW', label: 'Wide Images of Equipment', nameplate: false },
];

/**
 * FV-13 (D-84, D-55): the fixed sample the "Read details from photo" panel shows. Plainly fake values, labelled on screen
 * "Demo: sample result, AI not connected". Nothing is applied unless the person presses "Use this value".
 */
export const AI_SAMPLE: readonly { fieldCode: string; label: string; value: string }[] = [
  { fieldCode: 'MANUFACTURER', label: 'Manufacturer', value: 'SAMPLE MANUFACTURER' },
  { fieldCode: 'MODEL_NUMBER', label: 'Model', value: 'SAMPLE-MODEL-1' },
  { fieldCode: 'SERIAL_NUMBER', label: 'Serial number', value: 'SAMPLE-SN-0001' },
  { fieldCode: 'NATIONAL_BOARD_NUMBER', label: 'National Board number', value: 'SAMPLE-NB-0001' },
];

export interface CheckState {
  mark: Mark;
  /** The corrected value (only sent with Correction Required). */
  value: string;
  /** "Not in the list: type it" (manufacturer, model; D-84). */
  typed: boolean;
}

export interface FormState {
  checks: Record<string, CheckState>;
  values: Record<string, string>;
}

export const checkFields = (fields: readonly FieldFormField[]) => fields.filter((f) => f.formSection === 'CHECKED');
export const attributeFields = (fields: readonly FieldFormField[]) => fields.filter((f) => f.formSection === 'ATTRIBUTE');

/** Every check starts at Did Not Verify on an existing heater (B13); every input empty. */
export function initialState(fields: readonly FieldFormField[]): FormState {
  const checks: Record<string, CheckState> = {};
  for (const f of checkFields(fields)) checks[f.fieldCode] = { mark: 'DID_NOT_VERIFY', value: '', typed: false };
  const values: Record<string, string> = {};
  for (const f of attributeFields(fields)) values[f.fieldCode] = '';
  return { checks, values };
}

const NUMBER = /^-?(\d+\.?\d*|\.\d+)$/;
const INTEGER = /^-?\d+$/;

/** What is wrong with one typed value of this field, in a sentence; null when it looks fine. */
export function valueProblem(field: FieldFormField, raw: string): string | null {
  const v = raw.trim();
  if (v === '') return null;
  if (field.maxLength !== null && v.length > field.maxLength && field.dataType !== 'DATE') {
    return `At most ${field.maxLength} characters.`;
  }
  if (field.dataType === 'INTEGER' && !INTEGER.test(v)) return 'A whole number, please.';
  if (field.dataType === 'DECIMAL' && !NUMBER.test(v)) return 'A number, please (digits and one decimal point).';
  return null;
}

const sameValue = (field: FieldFormField, a: string, b: string): boolean => {
  if (a === b) return true;
  if ((field.dataType === 'DECIMAL' || field.dataType === 'INTEGER') && NUMBER.test(a) && NUMBER.test(b)) return Number(a) === Number(b);
  return false;
};

/** The problem of one check: a correction needs a value that differs from gold's and fits the field. */
export function checkProblem(field: FieldFormField, check: CheckState): string | null {
  if (check.mark !== 'CORRECTION_REQUIRED') return null;
  const v = check.value.trim();
  if (v === '') return 'Enter the correct value.';
  if (field.currentValue !== null && sameValue(field, field.currentValue, v)) return 'That is the value already held. Mark it Verified Correct instead.';
  return valueProblem(field, v);
}

/** Every problem the person must fix before Send, by field code. */
export function formProblems(fields: readonly FieldFormField[], state: FormState): Record<string, string> {
  const out: Record<string, string> = {};
  for (const f of checkFields(fields)) {
    const c = state.checks[f.fieldCode];
    const p = c ? checkProblem(f, c) : null;
    if (p) out[f.fieldCode] = p;
  }
  for (const f of attributeFields(fields)) {
    const p = valueProblem(f, state.values[f.fieldCode] ?? '');
    if (p) out[f.fieldCode] = p;
  }
  return out;
}

/** The marks sent with the visit: every check, with the value the person saw (the form's "value shown"). */
export function marksJson(fields: readonly FieldFormField[], state: FormState): string {
  return JSON.stringify(
    checkFields(fields).map((f) => {
      const c = state.checks[f.fieldCode] ?? { mark: 'DID_NOT_VERIFY', value: '', typed: false };
      return {
        field_code: f.fieldCode,
        mark: c.mark,
        value_shown: f.currentValue,
        ...(c.mark === 'CORRECTION_REQUIRED' ? { new_value: c.value.trim() } : {}),
      };
    })
  );
}

/** The attribute values sent: only the ones typed (an empty input changes nothing, D-82). */
export function valuesJson(fields: readonly FieldFormField[], state: FormState): string {
  return JSON.stringify(
    attributeFields(fields)
      .map((f) => ({ field_code: f.fieldCode, new_value: (state.values[f.fieldCode] ?? '').trim() }))
      .filter((v) => v.new_value !== '')
  );
}

/** How many checks are marked, for the step-1 header. */
export function markCounts(state: FormState): Record<Mark, number> {
  const out: Record<Mark, number> = { VERIFIED_CORRECT: 0, CORRECTION_REQUIRED: 0, DID_NOT_VERIFY: 0 };
  for (const c of Object.values(state.checks)) out[c.mark] += 1;
  return out;
}

/**
 * "Use this value" of the demo panel (FV-13): fills the matching correction and sets it to Correction Required; the
 * National Board number is an attribute input. A field the form does not offer is left alone.
 */
export function applySample(fields: readonly FieldFormField[], state: FormState, fieldCode: string, value: string): FormState {
  const field = fields.find((f) => f.fieldCode === fieldCode);
  if (!field || !field.isOffered) return state;
  if (field.formSection === 'ATTRIBUTE') return { ...state, values: { ...state.values, [fieldCode]: value } };
  return { ...state, checks: { ...state.checks, [fieldCode]: { mark: 'CORRECTION_REQUIRED', value, typed: true } } };
}

/** A new visit id, made once per visit so a repeated Send is recognised by the server (a safe retry). */
export function newVisitId(): string {
  return crypto.randomUUID();
}

/** Text shown for a request outcome in the Summary. */
export function outcomeText(outcome: string | null): string {
  if (outcome === 'CREATED') return 'Request created';
  if (outcome === 'DUPLICATE_SUPPRESSED') return 'Linked to the open request';
  return '';
}

export const markLabel = (mark: string): string =>
  MARKS.find((m) => m.mark === mark)?.label ?? (mark === 'VALUE_ENTERED' ? 'Value entered' : mark);
