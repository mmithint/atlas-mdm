import { describe, expect, it } from 'vitest';

import { buildTargetChoices } from '../equipment/request-dialog-model';
import { FIRED_TARGET, REPLACE_TARGET, formOptions, target } from '../equipment/test-fixtures';

import { detailRow } from './request-fixtures';
import { changedReason, findTarget, resubmitBanner, resubmitProblem, targetCodeOf, valueIsFixed } from './resubmit-model';

const CHOICES = buildTargetChoices([...formOptions().targets, REPLACE_TARGET(), target({ targetCode: 'H:equipment.serial', targetKind: 'H', fieldCode: null, columnName: 'serial', targetTable: 'equipment' })], []);
const choice = (code: string) => CHOICES.find((c) => c.targetCode === code) ?? null;

describe('targetCodeOf: the request dialog target of a stored request', () => {
  it('names each kind of target as the dialog does (03 section 4.2)', () => {
    expect(targetCodeOf(detailRow())).toBe('F:MANUFACTURER');
    expect(targetCodeOf(detailRow({ fieldCode: null, className: 'SYN_HEATER_CLASS', characteristicName: 'FIRED_UNFIRED' }))).toBe('C:SYN_HEATER_CLASS:FIRED_UNFIRED');
    expect(targetCodeOf(detailRow({ fieldCode: null, targetTable: 'equipment', columnName: 'serial' }))).toBe('H:equipment.serial');
  });

  it('finds a class replacement by the class replaced (its class name is already the new class)', () => {
    expect(targetCodeOf(detailRow({ changeAction: 'REPLACE_CLASS', fieldCode: null, className: 'SYN_OTHER_CLASS', oldValue: 'SYN_HEATER_CLASS' }))).toBe('R:SYN_HEATER_CLASS');
    expect(targetCodeOf(detailRow({ changeAction: 'REPLACE_CLASS', fieldCode: null, oldValue: null }))).toBeNull();
  });

  it('has none for a class addition without a catalogued field: its value is the class itself', () => {
    const add = detailRow({ changeAction: 'ADD_CLASS', fieldCode: null, className: 'SYN_EXTRA', columnName: null });
    expect(targetCodeOf(add)).toBeNull();
    expect(valueIsFixed(add)).toBe(true);
    expect(valueIsFixed(detailRow({ changeAction: 'ADD_CLASS', fieldCode: 'ADD_CLASS' }))).toBe(false);
    expect(valueIsFixed(detailRow())).toBe(false);
  });
});

describe('findTarget', () => {
  it('returns the dialog choice of the request target, or the class-free characteristic, or null', () => {
    expect(findTarget(detailRow(), CHOICES)?.targetCode).toBe('F:MANUFACTURER');
    expect(findTarget(detailRow({ changeAction: 'REPLACE_CLASS', fieldCode: null, oldValue: 'SYN_HEATER_CLASS' }), CHOICES)?.group).toBe('CLASSES');
    const starChoices = buildTargetChoices([{ ...FIRED_TARGET(), targetCode: 'C:*:FIRED_UNFIRED', className: null }], []);
    expect(findTarget(detailRow({ fieldCode: null, className: 'SYN_GONE', characteristicName: 'FIRED_UNFIRED' }), starChoices)?.targetCode).toBe('C:*:FIRED_UNFIRED');
    expect(findTarget(detailRow({ fieldCode: 'NOT_OFFERED' }), CHOICES)).toBeNull();
  });
});

describe('resubmitProblem', () => {
  const duty = choice('F:HEAT_DUTY');
  const fired = choice('C:SYN_HEATER_CLASS:FIRED_UNFIRED');

  it('Provide value needs a value; Resubmit may keep the proposed one', () => {
    expect(resubmitProblem('PROVIDE', '  ', '', null, [])).toBe('Enter the value.');
    expect(resubmitProblem('RESUBMIT', '', '', duty, [])).toBeNull();
  });

  it('checks a value by the target rules of the request dialog', () => {
    expect(resubmitProblem('RESUBMIT', 'abc', '', duty, [])).toMatch(/Enter a number/);
    expect(resubmitProblem('PROVIDE', '3.25', '', duty, [])).toBeNull();
    expect(resubmitProblem('PROVIDE', 'MAYBE', '', fired, ['FIRED', 'UNFIRED'])).toMatch(/allowed/);
    expect(resubmitProblem('PROVIDE', 'UNFIRED', '', fired, ['FIRED', 'UNFIRED'])).toBeNull();
  });

  it('without a known target only the lengths are checked (the server checks the rest)', () => {
    expect(resubmitProblem('PROVIDE', 'anything', '', null, [])).toBeNull();
    expect(resubmitProblem('PROVIDE', 'x'.repeat(401), '', null, [])).toMatch(/Too long/);
    expect(resubmitProblem('RESUBMIT', '', 'c'.repeat(1001), null, [])).toMatch(/comment is too long/);
    expect(resubmitProblem('RESUBMIT', '', '', null, [], 'r'.repeat(401))).toMatch(/reason is too long/);
    expect(resubmitProblem('RESUBMIT', '', '', null, [], 'r'.repeat(400))).toBeNull();
  });
});

describe('changedReason', () => {
  it('sends only a corrected reason, trimmed; unchanged or empty keeps the request reason (empty)', () => {
    expect(changedReason('Old reason', '  New reason ')).toBe('New reason');
    expect(changedReason('Old reason', ' Old reason ')).toBe('');
    expect(changedReason('Old reason', '   ')).toBe('');
    expect(changedReason(null, 'A reason')).toBe('A reason');
  });
});

describe('resubmitBanner', () => {
  it('says where the request went, and the value it now proposes', () => {
    expect(resubmitBanner('RESUBMIT', 'CR-000012', 'SYN-RESPONSIBLE-GROUP', 'SYNTHETIC MFR C')).toEqual({
      tone: 'success',
      title: 'CR-000012: The request was resubmitted. It now waits for SYN-RESPONSIBLE-GROUP (first stage) again.',
      detail: 'Proposed value: SYNTHETIC MFR C.',
    });
    expect(resubmitBanner('PROVIDE', 'CR-000012', 'SYN-RESPONSIBLE-GROUP', null).title).toMatch(/The value was provided/);
  });
});
