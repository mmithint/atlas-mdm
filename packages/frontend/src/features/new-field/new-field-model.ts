/**
 * The New field request form's logic, without React (APP-12; PLAN_3.0/11 section 7 NFR-01 to NFR-05; D-124 to D-128).
 * The checks here only help the person before sending: the procedure checks everything again and its refusal is what
 * counts (D-38). Words shown on screen are the client's terms ([REF-53:L0002]); stored codes are Devansh's (D-81).
 */
import type { NewFieldHeader, NewFieldMatch, NewFieldRequestClass, SubmitNewFieldInput } from './new-field-api';

export const OBJECT_LABEL: Readonly<Record<string, string>> = { EQUIPMENT: 'Equipment', FLOC: 'Functional location (FLOC)' };
export const DATA_TYPE_LABEL: Readonly<Record<string, string>> = { CHAR: 'Text', NUM: 'Number', DATE: 'Date' };
export const INPUT_LABEL: Readonly<Record<string, string>> = { FREE: 'Free entry', DROPDOWN: 'Drop-down' };
export const REQUIREMENT_LABEL: Readonly<Record<string, string>> = { REQUIRED: 'Required', OPTIONAL: 'Optional', CONDITIONAL: 'Conditional' };
export const SOURCE_LABEL: Readonly<Record<string, string>> = { SAP: 'In SAP', ATLAS: 'ATLAS attribute', REQUEST: 'Request' };

/** "Approved, sent to SAP governance" (D-81): what an approved new field request shows instead of "waiting for gold". */
export const SENT_TO_GOVERNANCE_NOTE = 'Approved, sent to SAP governance. Nothing further is tracked in the app.';

export const NAME_MAX = 30;
export const CLASS_MAX = 18;
export const VALUE_MAX = 70;

export interface Draft {
  objectType: string;
  name: string;
  description: string;
  dataType: string;
  inputType: string;
  unit: string;
  requirement: string;
  justification: string;
  notes: string;
  sampleData: string;
  classes: string[];
  /** One allowed value per line, as typed. */
  valuesText: string;
}

export const EMPTY_DRAFT: Draft = {
  objectType: 'EQUIPMENT',
  name: '',
  description: '',
  dataType: 'CHAR',
  inputType: 'DROPDOWN',
  unit: '',
  requirement: 'OPTIONAL',
  justification: '',
  notes: '',
  sampleData: '',
  classes: [],
  valuesText: '',
};

/** The name as it is stored: trimmed, upper case. */
export const normalName = (s: string): string => s.trim().toUpperCase();

/** The allowed values: one per line, trimmed, blanks dropped. */
export const valuesOf = (text: string): string[] =>
  text
    .split(/\r?\n/)
    .map((v) => v.trim())
    .filter((v) => v.length > 0);

/** Why the name cannot be sent, or null. */
export function nameProblem(name: string): string | null {
  const n = normalName(name);
  if (n === '') return 'Give the characteristic name.';
  if (n.length > NAME_MAX) return `At most ${NAME_MAX} characters (SAP).`;
  if (!/^[A-Z0-9_]+$/.test(n)) return 'Only letters, digits and the underscore (SAP naming).';
  return null;
}

/** Every problem the form can see before sending, by field. Empty = ready to send. */
export function draftProblems(d: Draft, matches: readonly NewFieldMatch[] = []): Record<string, string> {
  const p: Record<string, string> = {};
  const np = nameProblem(d.name);
  if (np) p['name'] = np;
  else {
    const block = matches.find((m) => m.isBlocking);
    if (block) p['name'] = blockingText(block);
  }
  if (d.description.trim() === '') p['description'] = 'Give a description.';
  else if (d.description.trim().length > 400) p['description'] = 'At most 400 characters.';
  if (d.classes.length === 0) p['classes'] = 'Pick at least one class.';
  const values = valuesOf(d.valuesText);
  if (d.inputType === 'DROPDOWN' && values.length === 0) p['values'] = 'A drop-down needs at least one allowed value.';
  else if (d.inputType === 'DROPDOWN') {
    const long = values.find((v) => v.length > VALUE_MAX);
    const seen = new Set<string>();
    const twice = values.find((v) => (seen.has(v.toUpperCase()) ? true : (seen.add(v.toUpperCase()), false)));
    if (long) p['values'] = `"${long.slice(0, 20)}…" is longer than ${VALUE_MAX} characters (SAP).`;
    else if (twice) p['values'] = `"${twice}" is listed twice.`;
  }
  if (d.unit.trim().length > 20) p['unit'] = 'At most 20 characters.';
  if (d.justification.trim() === '') p['justification'] = 'Say why the field is needed.';
  else if (d.justification.trim().length > 1000) p['justification'] = 'At most 1000 characters.';
  if (d.notes.trim().length > 1000) p['notes'] = 'At most 1000 characters.';
  if (d.sampleData.trim().length > 400) p['sampleData'] = 'At most 400 characters.';
  return p;
}

/** The sentence for a match that blocks the submit (D-127). */
export function blockingText(m: NewFieldMatch): string {
  if (m.source === 'SAP') return `${m.name} already exists in SAP. Use it instead of requesting a new one.`;
  if (m.source === 'ATLAS') return `${m.name} is already an ATLAS attribute.`;
  return `${m.name} is already requested in ${m.requestRef ?? 'another request'}${m.requestStatus ? ` (${m.requestStatus.toLowerCase().replace(/_/g, ' ')})` : ''}.`;
}

/** One line of the "does it already exist?" list. */
export function matchLine(m: NewFieldMatch): string {
  const where =
    m.source === 'SAP'
      ? m.classCount && m.classCount > 1
        ? ` · on ${m.classCount} classes`
        : m.className
          ? ` · class ${m.className}`
          : ''
      : m.source === 'REQUEST'
        ? ` · ${m.requestRef ?? ''}${m.requestStatus ? ` ${m.requestStatus.toLowerCase().replace(/_/g, ' ')}` : ''}`
        : '';
  return `${m.name}${m.description ? ` – ${m.description}` : ''}${where}`;
}

/** What the function receives. Free entry sends no values. */
export function toSubmitInput(d: Draft, requestId: number | null): SubmitNewFieldInput {
  return {
    objectType: d.objectType,
    proposedName: normalName(d.name),
    description: d.description.trim(),
    dataType: d.dataType,
    inputType: d.inputType,
    unit: d.unit.trim(),
    requirement: d.requirement,
    justification: d.justification.trim(),
    notes: d.notes.trim(),
    sampleData: d.sampleData.trim(),
    classesJson: JSON.stringify([...d.classes].sort()),
    valuesJson: d.inputType === 'DROPDOWN' ? JSON.stringify(valuesOf(d.valuesText)) : '',
    requestId: requestId ?? 0,
  };
}

/** A returned request back in the form (D-125). Classes no longer in the list are kept so the server names them. */
export function draftFromRequest(h: NewFieldHeader, classes: readonly NewFieldRequestClass[], values: readonly string[]): Draft {
  return {
    objectType: h.objectType || 'EQUIPMENT',
    name: h.proposedName,
    description: h.description,
    dataType: h.dataType || 'CHAR',
    inputType: h.inputType || 'FREE',
    unit: h.unit ?? '',
    requirement: h.requirement || 'OPTIONAL',
    justification: h.justification,
    notes: h.notes ?? '',
    sampleData: h.sampleData ?? '',
    classes: classes.map((c) => c.classCode),
    valuesText: values.join('\n'),
  };
}
