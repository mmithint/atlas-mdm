import { describe, expect, it } from 'vitest';

import { changesJson, fieldProblem, missingLabels, optionsFor, submitProblems, valuesJson, withPrefill, type FieldShape, type ListShape } from './new-heater-model';

const f = (over: Partial<FieldShape>): FieldShape => ({
  fieldCode: 'X',
  section: 'OPTIONAL',
  label: 'X',
  dataType: 'TEXT',
  maxLength: 30,
  listKind: 'NONE',
  domainName: null,
  parentFieldCode: null,
  isRequiredFinal: false,
  ...over,
});

const FIELDS: FieldShape[] = [
  f({ fieldCode: 'EQUIP_CLASS', section: 'IDENTITY', listKind: 'CLASS', maxLength: 20 }),
  f({ fieldCode: 'EQUIPMENT_DESCRIPTION', section: 'IDENTITY', maxLength: 40 }),
  f({ fieldCode: 'PID_TAG', section: 'IDENTITY', maxLength: 60 }),
  f({ fieldCode: 'EQUIPMENT_TAG_NUMBER', section: 'IDENTITY', maxLength: 25 }),
  f({ fieldCode: 'H:equipment.category_code', section: 'SAP', label: 'Category', listKind: 'DOMAIN', domainName: 'CAT', isRequiredFinal: true, prefillValue: 'M' }),
  f({ fieldCode: 'H:equipment.object_type', section: 'SAP', label: 'Object type', listKind: 'DOMAIN', domainName: 'OT', parentFieldCode: 'H:equipment.category_code', isRequiredFinal: true }),
  f({ fieldCode: 'H:equipment.startup_date', section: 'SAP', label: 'Start-up date', dataType: 'DATE', isRequiredFinal: true }),
];

describe('new heater model', () => {
  it('pre-fills only what the person has not touched', () => {
    expect(withPrefill(FIELDS, {}, new Set())).toMatchObject({ 'H:equipment.category_code': 'M' });
    expect(withPrefill(FIELDS, { 'H:equipment.category_code': 'Z' }, new Set(['H:equipment.category_code']))['H:equipment.category_code']).toBe('Z');
  });

  it('lists the options under the parent value', () => {
    const lists: ListShape[] = [
      { listKind: 'DOMAIN', domainName: 'OT', parentCode: 'M', code: 'HEATER', label: 'Heater' },
      { listKind: 'DOMAIN', domainName: 'OT', parentCode: 'P', code: 'PUMP', label: 'Pump' },
      { listKind: 'CLASS', domainName: null, parentCode: '', code: 'SYN_CLASS', label: 'Syn' },
    ];
    const ot = FIELDS[5] as FieldShape;
    expect(optionsFor(ot, lists, { 'H:equipment.category_code': 'M' }).map((o) => o.code)).toEqual(['HEATER']);
    expect(optionsFor(FIELDS[0] as FieldShape, lists, {}).map((o) => o.code)).toEqual(['SYN_CLASS']);
  });

  it('checks lengths, numbers and dates', () => {
    expect(fieldProblem(f({ maxLength: 3 }), 'abcd')).toMatch(/3 characters/);
    expect(fieldProblem(f({ dataType: 'INTEGER' }), '1.5')).toMatch(/whole/);
    expect(fieldProblem(f({ dataType: 'DECIMAL' }), '1.5')).toBeNull();
    expect(fieldProblem(f({ dataType: 'DECIMAL' }), 'abc')).toMatch(/number/);
    expect(fieldProblem(f({ dataType: 'DATE' }), '15/01/2026')).toMatch(/yyyy-mm-dd/);
    expect(fieldProblem(f({ dataType: 'DATE' }), '2026-01-15')).toBeNull();
  });

  it('needs the parent, the class, a description and one of the two tags', () => {
    const p = submitProblems(FIELDS, {}, false);
    expect(Object.keys(p).sort()).toEqual(['EQUIPMENT_DESCRIPTION', 'EQUIP_CLASS', '_PARENT', '_TAG'].sort());
    expect(submitProblems(FIELDS, { EQUIP_CLASS: 'C', EQUIPMENT_DESCRIPTION: 'D', EQUIPMENT_TAG_NUMBER: 'T' }, true)).toEqual({});
  });

  it('sends only non-blank values of known fields', () => {
    expect(JSON.parse(valuesJson(FIELDS, { EQUIP_CLASS: ' C ', PID_TAG: '', NOT_A_FIELD: 'x' }))).toEqual([{ field_code: 'EQUIP_CLASS', value: 'C' }]);
  });

  it('names the missing Details for SAP and the changed values', () => {
    expect(missingLabels(FIELDS, { 'H:equipment.category_code': 'M' })).toEqual(['Object type', 'Start-up date']);
    const codes = ['H:equipment.startup_date', 'H:equipment.object_type'];
    expect(changesJson({ 'H:equipment.object_type': 'A' }, { 'H:equipment.object_type': 'A' }, codes)).toBeNull();
    expect(JSON.parse(changesJson({}, { 'H:equipment.startup_date': '2026-01-15' }, codes) ?? '[]')).toEqual([
      { field_code: 'H:equipment.startup_date', value: '2026-01-15' },
    ]);
  });
});
