import { describe, expect, it } from 'vitest';

import { statusBadge, targetText } from './request-status';

describe('request status words', () => {
  it('an approved request waits for gold (D-95)', () => {
    expect(statusBadge('APPROVED').text).toBe('Approved, waiting for gold');
  });

  it('an unknown status is shown as its own words', () => {
    expect(statusBadge('ON_HOLD').text).toBe('on hold');
  });
});

describe('targetText', () => {
  it('a class replacement reads "Replace class: old → new" (D-75)', () => {
    expect(targetText({ changeAction: 'REPLACE_CLASS', oldValue: 'SYN_CLASS_OLD', newValue: 'SYN_CLASS_NEW', targetLabel: 'Replace class SYN_CLASS_OLD' })).toBe(
      'Replace class: SYN_CLASS_OLD → SYN_CLASS_NEW'
    );
    expect(targetText({ changeAction: 'REPLACE_CLASS', oldValue: null, newValue: 'SYN_CLASS_NEW' })).toBe('Replace class: — → SYN_CLASS_NEW');
  });

  it('anything else is its label, else its field code, else empty', () => {
    expect(targetText({ changeAction: 'SET', targetLabel: 'Manufacturer', fieldCode: 'MANUFACTURER' })).toBe('Manufacturer');
    expect(targetText({ changeAction: 'ADD_CLASS', targetLabel: '', fieldCode: 'ADD_CLASS' })).toBe('ADD_CLASS');
    expect(targetText({})).toBe('');
  });
});
