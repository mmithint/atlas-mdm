import { describe, expect, it } from 'vitest';

import { badge } from '@/components/ui';

import { classesText, fixReason, outcomeLabel, requestModeLabel, sourceNotice, targetText, verdictBadge, verdictLabel } from './rules-model';

describe('rules-model', () => {
  it('uses the client\'s words for the request modes (V-17)', () => {
    expect(requestModeLabel('CREATE_REQUEST')).toBe('Auto-route');
    expect(requestModeLabel('REPORT_ONLY')).toBe('Manual (report only)');
    expect(requestModeLabel(null)).toBe('Unknown');
  });

  it('names a verdict and never shows "not run" as valid', () => {
    expect(verdictLabel('INVALID')).toBe('Invalid');
    expect(verdictLabel('NOT_RUN')).toBe('Not run yet');
    expect(verdictBadge('VALID')).toBe(badge.success);
    expect(verdictBadge('NOT_RUN')).toBe(badge.neutral);
  });

  it('says what a finding points at', () => {
    const none = { targetTable: null, columnName: null, className: null, characteristicName: null };
    expect(targetText({ ...none, targetTable: 'equipment', columnName: 'manufacturer' })).toBe('manufacturer');
    expect(targetText({ ...none, characteristicName: 'VE_FIRED_OR_UNFIRED', className: 'HEATER_TREATER' })).toBe('VE_FIRED_OR_UNFIRED (class HEATER_TREATER)');
    expect(targetText({ ...none, targetTable: 'equipment_class', className: 'LINE_HEATER' })).toBe('class LINE_HEATER');
  });

  it('reads the class list, * meaning every class', () => {
    expect(classesText('*')).toBe('Every class');
    expect(classesText('A, B')).toBe('A, B');
    expect(classesText(null)).toBe('No class named');
  });

  it('words what happened to a finding, by request mode when nothing happened', () => {
    expect(outcomeLabel('DUPLICATE_SUPPRESSED', 'CREATE_REQUEST')).toBe('Already requested');
    expect(outcomeLabel(null, 'REPORT_ONLY')).toBe('Reported only');
    expect(outcomeLabel(null, 'CREATE_REQUEST')).toBe('Not processed yet');
  });

  it('labels the stand-in rules as running on the seed (RUL-09), and says nothing for the real ones', () => {
    expect(sourceNotice('DEV')).toMatch(/stand-in rules engine/);
    expect(sourceNotice('DEV')).toMatch(/seed/);
    expect(sourceNotice('DEV')).not.toMatch(/synthetic/);
    expect(sourceNotice(null)).toMatch(/stand-in/);
    expect(sourceNotice('RULES')).toBeNull();
    expect(sourceNotice('GOLD')).toBeNull();
  });

  it('builds the Fix reason within the server\'s 400 characters', () => {
    expect(fixReason('R1', 'Bad value')).toBe('Rule R1: Bad value');
    expect(fixReason('R1', null)).toBe('Rule R1: flagged by the rule');
    expect(fixReason('R1', 'x'.repeat(500))).toHaveLength(400);
  });
});
