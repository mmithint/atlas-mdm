import { describe, expect, it } from 'vitest';

import type { RuleStatusRow } from './equipment-api';
import { fixBlock } from './rule-badges-model';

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
