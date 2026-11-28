import { describe, expect, it } from 'vitest';

import type { FieldFormField } from './field-api';
import { applySample, checkProblem, formProblems, initialState, markCounts, marksJson, valueProblem, valuesJson } from './field-model';
import { base64Bytes, fitWithin } from './photo-shrink';

const field = (over: Partial<FieldFormField>): FieldFormField => ({
  fieldCode: 'MANUFACTURER',
  formLabel: 'Equipment Manufacturer',
  formSection: 'CHECKED',
  entityType: 'EQUIPMENT',
  dataType: 'TEXT',
  maxLength: 30,
  unit: null,
  allowsDoesNotExist: true,
  listKind: 'GOLD_MANUFACTURER',
  currentValue: 'ACME',
  currentLabel: null,
  isOffered: true,
  openRequestRef: null,
  displayOrder: 1,
  ...over,
});

const FIELDS = [
  field({}),
  field({ fieldCode: 'SERIAL_NUMBER', formLabel: 'Equipment Serial Number', currentValue: 'SN-1', listKind: 'NONE', allowsDoesNotExist: false, displayOrder: 2 }),
  field({ fieldCode: 'BURNER_COUNT', formLabel: 'Burner Count (Internals)', formSection: 'ATTRIBUTE', dataType: 'INTEGER', maxLength: 5, currentValue: null, listKind: 'NONE', displayOrder: 21 }),
  field({ fieldCode: 'DESIGN_PRESSURE', formLabel: 'Design Pressure (PSIG)', formSection: 'ATTRIBUTE', dataType: 'DECIMAL', maxLength: 12, currentValue: '150', listKind: 'NONE', displayOrder: 25 }),
  field({ fieldCode: 'NATIONAL_BOARD_NUMBER', formLabel: 'National Board Number', formSection: 'ATTRIBUTE', currentValue: null, listKind: 'NONE', displayOrder: 28 }),
];

describe('initial state (B13)', () => {
  it('every check starts at Did Not Verify, every input empty', () => {
    const s = initialState(FIELDS);
    expect(Object.values(s.checks).map((c) => c.mark)).toEqual(['DID_NOT_VERIFY', 'DID_NOT_VERIFY']);
    expect(s.values).toEqual({ BURNER_COUNT: '', DESIGN_PRESSURE: '', NATIONAL_BOARD_NUMBER: '' });
    expect(markCounts(s)).toEqual({ VERIFIED_CORRECT: 0, CORRECTION_REQUIRED: 0, DID_NOT_VERIFY: 2 });
  });
});

describe('entry checks shown before Send', () => {
  it('length, whole number and number', () => {
    expect(valueProblem(field({ maxLength: 5 }), 'ABCDEF')).toMatch(/At most 5/);
    expect(valueProblem(FIELDS[2]!, '2.5')).toMatch(/whole number/);
    expect(valueProblem(FIELDS[3]!, '1,500')).toMatch(/number/);
    expect(valueProblem(FIELDS[3]!, '-12.75')).toBeNull();
    expect(valueProblem(FIELDS[3]!, '')).toBeNull();
  });

  it('a correction needs a value that changes something', () => {
    const f = FIELDS[1]!;
    expect(checkProblem(f, { mark: 'CORRECTION_REQUIRED', value: ' ', typed: false })).toMatch(/correct value/);
    expect(checkProblem(f, { mark: 'CORRECTION_REQUIRED', value: 'SN-1', typed: false })).toMatch(/already held/);
    expect(checkProblem(f, { mark: 'CORRECTION_REQUIRED', value: 'SN-2', typed: false })).toBeNull();
    expect(checkProblem(f, { mark: 'VERIFIED_CORRECT', value: '', typed: false })).toBeNull();
  });

  it('numbers are compared as numbers', () => {
    expect(checkProblem(field({ dataType: 'DECIMAL', currentValue: '150' }), { mark: 'CORRECTION_REQUIRED', value: '150.0', typed: false })).toMatch(/already held/);
  });

  it('collects the problems by field', () => {
    const s = initialState(FIELDS);
    s.checks['SERIAL_NUMBER'] = { mark: 'CORRECTION_REQUIRED', value: '', typed: false };
    s.values['BURNER_COUNT'] = 'two';
    expect(Object.keys(formProblems(FIELDS, s)).sort()).toEqual(['BURNER_COUNT', 'SERIAL_NUMBER']);
  });
});

describe('what is sent', () => {
  it('every check, with the value shown; the new value only for a correction', () => {
    const s = initialState(FIELDS);
    s.checks['MANUFACTURER'] = { mark: 'VERIFIED_CORRECT', value: 'ignored', typed: false };
    s.checks['SERIAL_NUMBER'] = { mark: 'CORRECTION_REQUIRED', value: ' SN-2 ', typed: false };
    expect(JSON.parse(marksJson(FIELDS, s))).toEqual([
      { field_code: 'MANUFACTURER', mark: 'VERIFIED_CORRECT', value_shown: 'ACME' },
      { field_code: 'SERIAL_NUMBER', mark: 'CORRECTION_REQUIRED', value_shown: 'SN-1', new_value: 'SN-2' },
    ]);
  });

  it('only the attribute values typed (D-82)', () => {
    const s = initialState(FIELDS);
    s.values['DESIGN_PRESSURE'] = ' 175 ';
    expect(JSON.parse(valuesJson(FIELDS, s))).toEqual([{ field_code: 'DESIGN_PRESSURE', new_value: '175' }]);
  });
});

describe('the demo sample (FV-13)', () => {
  it('"Use this value" fills a correction, or the National Board input', () => {
    let s = initialState(FIELDS);
    s = applySample(FIELDS, s, 'MANUFACTURER', 'SAMPLE MANUFACTURER');
    expect(s.checks['MANUFACTURER']).toEqual({ mark: 'CORRECTION_REQUIRED', value: 'SAMPLE MANUFACTURER', typed: true });
    s = applySample(FIELDS, s, 'NATIONAL_BOARD_NUMBER', 'SAMPLE-NB-0001');
    expect(s.values['NATIONAL_BOARD_NUMBER']).toBe('SAMPLE-NB-0001');
  });

  it('leaves a field alone that is not offered or not on the form', () => {
    const fields = [field({ isOffered: false })];
    const s = initialState(fields);
    expect(applySample(fields, s, 'MANUFACTURER', 'X')).toBe(s);
    expect(applySample(fields, s, 'MODEL_NUMBER', 'X')).toBe(s);
  });
});

describe('photo size (D-110)', () => {
  it('keeps the shape, longest side 1600', () => {
    expect(fitWithin(4032, 3024)).toEqual({ width: 1600, height: 1200 });
    expect(fitWithin(3024, 4032)).toEqual({ width: 1200, height: 1600 });
    expect(fitWithin(800, 600)).toEqual({ width: 800, height: 600 });
  });

  it('counts the bytes of base64', () => {
    expect(base64Bytes(Buffer.from('abc').toString('base64'))).toBe(3);
    expect(base64Bytes(Buffer.from('abcd').toString('base64'))).toBe(4);
  });
});
