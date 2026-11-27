import { describe, expect, it } from 'vitest';

import type { RuleStatusRow } from './equipment-api';
import { fixBlock, fixStart } from './rule-badges-model';

const row = (over: Partial<RuleStatusRow>): RuleStatusRow =>
  ({ ruleId: 'R', ruleStatus: 'INVALID', requestId: null, fixTargetCode: 'F:MANUFACTURER', ...over }) as RuleStatusRow;
const free = () => null;
const yes = () => true;

describe('fixBlock', () => {
  it('allows Fix on an invalid finding without a request, on a target the person may request', () => {
    expect(fixBlock(row({}), free, yes)).toBeNull();
  });

  it('says why not, in order: not invalid, already a request, no target, not offered, then the reason of the page', () => {
    expect(fixBlock(row({ ruleStatus: 'VALID' }), free, yes)).toBe('Nothing to fix.');
    expect(fixBlock(row({ requestId: 4 }), free, yes)).toBe('This finding is already a request.');
    expect(fixBlock(row({ fixTargetCode: null }), free, yes)).toMatch(/cannot change/);
    expect(fixBlock(row({}), free, () => false)).toMatch(/may not request/);
    expect(fixBlock(row({}), () => 'You are not allowed to submit change requests.', yes)).toBe('You are not allowed to submit change requests.');
  });
});

describe('fixStart (D-75: Fix also replaces a class)', () => {
  it('opens on the rule target with its value and a reason', () => {
    const start = fixStart(row({ ruleId: 'SYN_RULE', fixTargetCode: 'F:MANUFACTURER', fixValue: 'SYNTHETIC MFR B', violationDescription: 'looks wrong' }));
    expect(start).toMatchObject({ targetCode: 'F:MANUFACTURER', value: 'SYNTHETIC MFR B' });
    expect(start?.reason).toMatch(/SYN_RULE/);
  });

  it('a class replacement opens on R:<class replaced> with the new class, from the request value or else the proposed value', () => {
    expect(fixStart(row({ fixTargetCode: 'R:SYN_CLASS_OLD', fixValue: 'SYN_CLASS_NEW', proposedValue: 'SYN_CLASS_NEW' }))).toMatchObject({
      targetCode: 'R:SYN_CLASS_OLD',
      value: 'SYN_CLASS_NEW',
    });
    expect(fixStart(row({ fixTargetCode: 'R:SYN_CLASS_OLD', fixValue: null, proposedValue: 'SYN_CLASS_NEW' }))?.value).toBe('SYN_CLASS_NEW');
    expect(fixStart(row({ fixTargetCode: 'F:MANUFACTURER', fixValue: null, proposedValue: 'X' }))?.value).toBe('');
  });

  it('no target, no start; a replacement the person may not request says so', () => {
    expect(fixStart(row({ fixTargetCode: null }))).toBeNull();
    expect(fixBlock(row({ fixTargetCode: 'R:SYN_CLASS_OLD' }), free, () => false)).toBe('You may not ask to replace this class.');
  });
});
