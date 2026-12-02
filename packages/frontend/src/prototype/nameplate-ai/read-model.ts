/**
 * PROTOTYPE. "Read nameplate with AI" for Field view, Verify step: everything is mocked in the browser. No backend,
 * no model, no file storage; results live in memory and reset on reload.
 *
 * To remove the prototype: set NAMEPLATE_AI_PROTOTYPE to false (the old helper card comes back) or delete this
 * folder and the few lines marked "PROTOTYPE nameplate-ai" in field-verify/verify-table.component.tsx.
 */
import { FIELDS, type FieldDef, type SampleHeater } from '@/features/field-verify/config';

import results from './mock-results.json';

export const NAMEPLATE_AI_PROTOTYPE = true;

export type Scenario = 'clean' | 'glare' | 'noPlate' | 'error';

export const SCENARIOS: readonly { value: Scenario; label: string }[] = [
  { value: 'clean', label: 'Clean' },
  { value: 'glare', label: 'Glare' },
  { value: 'noPlate', label: 'No plate found' },
  { value: 'error', label: 'Error' },
];

/** Below this a value is not offered: "Can't read", check by eye. */
export const READABLE = 60;

export interface Box {
  x: number;
  y: number;
  w: number;
  h: number;
}

export type Verdict = 'match' | 'differs' | 'unreadable';

export interface ReadRow {
  n: number;
  field: FieldDef;
  sap: string | null;
  read: string;
  confidence: number;
  box: Box;
  verdict: Verdict;
}

const norm = (v: string | null) => (v ?? '').toLowerCase().replace(/[^a-z0-9.]/g, '');
const same = (a: string | null, b: string) => {
  const x = Number(a);
  const y = Number(b);
  return a !== null && a.trim() !== '' && !Number.isNaN(x) && !Number.isNaN(y) ? x === y : norm(a) === norm(b);
};

/** The reader's raw finds for a scenario, compared with the heater's SAP values. */
export function readPlate(scenario: 'clean' | 'glare', heater: SampleHeater): ReadRow[] {
  const raw: { fieldKey: string; value: string; confidence: number; box: Box }[] = results[scenario];
  return raw.flatMap((r, i) => {
    const field = FIELDS.find((f) => f.key === r.fieldKey);
    if (!field) return [];
    const sap = heater.sap[r.fieldKey] ?? null;
    const verdict: Verdict = r.confidence < READABLE ? 'unreadable' : same(sap, r.value) ? 'match' : 'differs';
    return [{ n: i + 1, field, sap, read: r.value, confidence: r.confidence, box: r.box, verdict }];
  });
}

/** "Not on this plate": the editable fields the plate does not show. */
export function notOnPlate(rows: readonly ReadRow[]): string[] {
  const found = new Set(rows.map((r) => r.field.key));
  return FIELDS.filter((f) => !f.locked && !found.has(f.key)).map((f) => f.label);
}

/** One change the person applies: what the Verify list should become. */
export interface Suggestion {
  key: string;
  status: 'CORRECT' | 'CORRECTION';
  value: string;
  confidence: number;
}

export interface Applied {
  at: number;
  scenario: 'clean' | 'glare';
  rows: ReadRow[];
  /** Which rows were ticked and the value used (a typed value for a "Can't read" row). */
  used: Record<string, string>;
  count: number;
}
