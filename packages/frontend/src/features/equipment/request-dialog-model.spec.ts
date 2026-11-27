import { describe, expect, it } from 'vitest';

import type { EntityRef } from './change-request-api';
import {
  REASON_MAX,
  buildCreateArguments,
  buildTargetChoices,
  canSubmit,
  sameValue,
  submitBlockReason,
  valueHint,
  valueProblem,
  valuesFor,
  type TargetChoice,
} from './request-dialog-model';
import { FIRED_VALUES, REPLACE_TARGET, formOptions, target } from './test-fixtures';

const ENTITY: EntityRef = { entityType: 'EQUIPMENT', atlasEntityId: -1 };

function choice(code: string): TargetChoice {
  const found = buildTargetChoices(formOptions().targets, []).find((c) => c.targetCode === code);
  if (!found) throw new Error(`no ${code}`);
  return found;
}

describe('buildTargetChoices', () => {
  it('groups fields, characteristics and classes and keeps the server order', () => {
    const all = buildTargetChoices(
      [
        ...formOptions().targets,
        target({ targetCode: 'K:SYN_EXTRA', targetKind: 'K', fieldCode: null, label: 'Add SYN_EXTRA', changeAction: 'ADD_CLASS', dataType: 'CLASS', currentValue: null }),
      ],
      []
    );
    expect(all.map((c) => [c.targetCode, c.group])).toEqual([
      ['F:MANUFACTURER', 'FIELDS'],
      ['F:HEAT_DUTY', 'FIELDS'],
      ['C:SYN_HEATER_CLASS:FIRED_UNFIRED', 'CHARACTERISTICS'],
      ['K:SYN_EXTRA', 'CLASSES'],
    ]);
  });

  it('puts "replace class" (D-75) in the Classes group, with the class now as its current value', () => {
    const [r] = buildTargetChoices([REPLACE_TARGET()], []);
    expect(r).toMatchObject({ group: 'CLASSES', changeAction: 'REPLACE_CLASS', current: 'SYN_HEATER_CLASS', valuesFromList: true });
    expect(valueHint(r!)).toBe('Choose the class that replaces SYN_HEATER_CLASS.');
    expect(sameValue(r!, 'SYN_HEATER_CLASS')).toBe(true);
    expect(canSubmit(r!, 'SYN_OTHER_CLASS', 'Wrong class', ['SYN_OTHER_CLASS'])).toBe(true);
    // the old value sent is the class replaced; the new value is the new class
    expect(buildCreateArguments(ENTITY, r!, 'SYN_OTHER_CLASS', 'Wrong class')).toMatchObject({
      targetCode: 'R:SYN_HEATER_CLASS',
      oldValue: 'SYN_HEATER_CLASS',
      newValue: 'SYN_OTHER_CLASS',
    });
  });

  it('adds the approval route of a catalogued field', () => {
    const [first] = buildTargetChoices([target()], [{ fieldCode: 'MANUFACTURER', responsibleRole: 'R', accountableRole: 'A' }]);
    expect(first?.responsibleRole).toBe('R');
    expect(first?.accountableRole).toBe('A');
  });

  it('marks a blocked target with the server reason, or a default one', () => {
    const [a, b] = buildTargetChoices(
      [target({ isBlocked: true, blockedReason: 'Admins only.' }), target({ targetCode: 'F:X', isBlocked: true, blockedReason: null })],
      []
    );
    expect(a?.unavailableReason).toBe('Admins only.');
    expect(b?.unavailableReason).toMatch(/admin/);
  });

  it('treats a blank current value as none and a list source as a drop-down', () => {
    const [t] = buildTargetChoices([target({ currentValue: '  ', listSource: 'FIELD_VALUES' })], []);
    expect(t?.current).toBeNull();
    expect(t?.valuesFromList).toBe(true);
  });
});

describe('submitBlockReason', () => {
  it('says why nothing can be requested, step by step', () => {
    expect(submitBlockReason({ person: 'loading', options: { status: 'loading' } })).toMatch(/Checking who/);
    expect(submitBlockReason({ person: 'not-registered', options: { status: 'loading' } })).toMatch(/not linked/);
    expect(submitBlockReason({ person: 'registered', options: { status: 'error', message: 'boom' } })).toMatch(/boom/);
    expect(submitBlockReason({ person: 'registered', options: { status: 'ready', canSubmit: false } })).toMatch(/not allowed/);
    expect(submitBlockReason({ person: 'registered', options: { status: 'ready', canSubmit: true } })).toBeNull();
  });
});

describe('valuesFor', () => {
  it('returns only the values of the target, in order', () => {
    const shuffled = [...FIRED_VALUES()].reverse();
    expect(valuesFor(shuffled, 'C:SYN_HEATER_CLASS:FIRED_UNFIRED').map((v) => v.value)).toEqual(['FIRED', 'UNFIRED']);
    expect(valuesFor(shuffled, 'F:MANUFACTURER')).toEqual([]);
  });
});

describe('sameValue', () => {
  it('compares text exactly and numbers as numbers', () => {
    expect(sameValue(choice('F:MANUFACTURER'), 'SYNTHETIC MFR A')).toBe(true);
    expect(sameValue(choice('F:MANUFACTURER'), 'synthetic mfr a')).toBe(false);
    expect(sameValue(choice('F:HEAT_DUTY'), '2.50')).toBe(true);
    expect(sameValue(choice('F:HEAT_DUTY'), '2.6')).toBe(false);
  });

  it('never calls a class addition the same', () => {
    const [k] = buildTargetChoices([target({ targetCode: 'K:SYN', changeAction: 'ADD_CLASS', currentValue: 'SYN' })], []);
    expect(k && sameValue(k, 'SYN')).toBe(false);
  });
});

describe('valueProblem', () => {
  it('checks length, numbers, decimals and the list', () => {
    expect(valueProblem(choice('F:MANUFACTURER'), 'x'.repeat(31), [])).toMatch(/Too long/);
    expect(valueProblem(choice('F:HEAT_DUTY'), 'abc', [])).toMatch(/number/);
    expect(valueProblem(choice('F:HEAT_DUTY'), '1.12345', [])).toMatch(/4 decimals/);
    expect(valueProblem(choice('F:HEAT_DUTY'), '-1.5', [])).toBeNull();
    expect(valueProblem(choice('C:SYN_HEATER_CLASS:FIRED_UNFIRED'), 'MAYBE', ['FIRED', 'UNFIRED'])).toMatch(/allowed/);
    expect(valueProblem(choice('C:SYN_HEATER_CLASS:FIRED_UNFIRED'), 'UNFIRED', ['FIRED', 'UNFIRED'])).toBeNull();
    expect(valueProblem(choice('F:MANUFACTURER'), '   ', [])).toBeNull();
  });
});

describe('valueHint', () => {
  it('says what is expected', () => {
    expect(valueHint(choice('F:HEAT_DUTY'))).toMatch(/MMBTU\/hr/);
    expect(valueHint(choice('C:SYN_HEATER_CLASS:FIRED_UNFIRED'))).toMatch(/allowed/);
    expect(valueHint(choice('F:MANUFACTURER'))).toMatch(/30 characters/);
  });
});

describe('canSubmit', () => {
  const t = choice('F:MANUFACTURER');
  it('needs a target, a new valid value and a reason', () => {
    expect(canSubmit(null, 'X', 'why', [])).toBe(false);
    expect(canSubmit(t, '', 'why', [])).toBe(false);
    expect(canSubmit(t, 'SYNTHETIC MFR A', 'why', [])).toBe(false);
    expect(canSubmit(t, 'SYNTHETIC MFR B', '  ', [])).toBe(false);
    expect(canSubmit(t, 'SYNTHETIC MFR B', 'x'.repeat(REASON_MAX + 1), [])).toBe(false);
    expect(canSubmit(t, 'SYNTHETIC MFR B', 'nameplate', [])).toBe(true);
  });

  it('refuses a blocked target', () => {
    const [blocked] = buildTargetChoices([target({ isBlocked: true })], []);
    expect(blocked && canSubmit(blocked, 'SYNTHETIC MFR B', 'nameplate', [])).toBe(false);
  });
});

describe('buildCreateArguments', () => {
  it('sends the object by ATLAS id and the target by code, with the value the person saw', () => {
    expect(buildCreateArguments(ENTITY, choice('F:MANUFACTURER'), ' SYNTHETIC MFR B ', ' nameplate ')).toEqual({
      source: 'MANUAL',
      entityType: 'EQUIPMENT',
      atlasEntityId: -1,
      targetCode: 'F:MANUFACTURER',
      oldValue: 'SYNTHETIC MFR A',
      newValue: 'SYNTHETIC MFR B',
      reason: 'nameplate',
      comment: '',
      evidenceJson: '',
    });
  });

  it('sends no old value for a class addition', () => {
    const [k] = buildTargetChoices([target({ targetCode: 'K:SYN', changeAction: 'ADD_CLASS', currentValue: 'SYN' })], []);
    expect(k && buildCreateArguments(ENTITY, k, 'SYN', 'why').oldValue).toBe('');
  });
});
