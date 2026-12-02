import { describe, expect, it } from 'vitest';

import { detailRow, eventRow } from './request-fixtures';
import { progressSteps, shortUtc } from './request-progress-model';

const steps = (over: Parameters<typeof detailRow>[0], events = [eventRow(1)]) => progressSteps(detailRow(over), events);
const states = (over: Parameters<typeof detailRow>[0], events = [eventRow(1)]) => steps(over, events)?.steps.map((s) => `${s.key}:${s.state}`);

describe('shortUtc', () => {
  it('writes day, month and the time in UTC, without the year', () => {
    expect(shortUtc('2026-11-17T09:30:00.000Z')).toBe('17 Nov, 09:30');
    expect(shortUtc('2026-01-02T23:05:00.000Z')).toBe('2 Jan, 23:05');
  });

  it('leaves a blank or unreadable time out', () => {
    expect(shortUtc(null)).toBeNull();
    expect(shortUtc('')).toBeNull();
    expect(shortUtc('not a time')).toBeNull();
  });
});

describe('progressSteps', () => {
  it('waits at the responsible stage for a request that waits for responsible approval', () => {
    expect(states({ requestStatus: 'PENDING_RESPONSIBLE' })).toEqual(['submitted:done', 'responsible:current', 'accountable:upcoming', 'sap:upcoming']);
    expect(steps({ requestStatus: 'PENDING_RESPONSIBLE' })?.reached).toBe(1);
  });

  it('waits at the accountable stage once the first one is approved', () => {
    expect(states({ requestStatus: 'PENDING_ACCOUNTABLE' })).toEqual(['submitted:done', 'responsible:done', 'accountable:current', 'sap:upcoming']);
    expect(steps({ requestStatus: 'PENDING_ACCOUNTABLE' })?.reached).toBe(2);
  });

  it('waits on the SAP export once approved', () => {
    expect(states({ requestStatus: 'APPROVED' })).toEqual(['submitted:done', 'responsible:done', 'accountable:done', 'sap:current']);
    expect(steps({ requestStatus: 'APPROVED' })?.reached).toBe(3);
  });

  it('is done once gold says SAP matches or SAP was never needed', () => {
    for (const sapSyncStatus of ['InSync', 'AtlasOnly']) {
      expect(states({ requestStatus: 'APPROVED', sapSyncStatus })).toEqual(['submitted:done', 'responsible:done', 'accountable:done', 'sap:done']);
    }
    // a mismatch, a rejection or a submission is not the end
    expect(states({ requestStatus: 'APPROVED', sapSyncStatus: 'Mismatch' })?.at(-1)).toBe('sap:current');
    expect(states({ requestStatus: 'APPROVED', sapSyncStatus: 'Submitted' })?.at(-1)).toBe('sap:current');
  });

  it('draws nothing for a request that is not moving through the approval', () => {
    for (const requestStatus of ['DRAFT', 'RETURNED', 'REJECTED', 'CANCELLED', 'SOMETHING_NEW']) {
      expect(steps({ requestStatus })).toBeNull();
    }
  });

  it('ends a new field request at the second approval: it is sent to SAP governance and nothing more is tracked', () => {
    expect(states({ requestStatus: 'PENDING_ACCOUNTABLE', sourceType: 'NEW_CHARACTERISTIC' })).toEqual(['submitted:done', 'responsible:done', 'accountable:current']);
    expect(states({ requestStatus: 'APPROVED', sourceType: 'NEW_CHARACTERISTIC' })).toEqual(['submitted:done', 'responsible:done', 'accountable:done']);
    expect(steps({ requestStatus: 'APPROVED', sourceType: 'NEW_CHARACTERISTIC' })?.reached).toBe(2);
  });

  it('names the steps in the words the page already uses', () => {
    expect(steps({})?.steps.map((s) => s.label)).toEqual(['Submitted', 'Responsible (first stage)', 'Accountable (second stage)', 'SAP export']);
    expect(steps({})?.steps.map((s) => s.shortLabel)).toEqual(['Submitted', 'Responsible', 'Accountable', 'SAP export']);
  });

  it('says who submitted the request and when, and which group has to act', () => {
    const [submitted, responsible, accountable, sap] = steps({})?.steps ?? [];
    expect(submitted?.detail).toBe('t3.requester@example.test · 17 Nov, 09:30');
    expect(responsible?.detail).toBe('SYN-RESPONSIBLE-GROUP');
    expect(accountable?.detail).toBe('SYN-ACCOUNTABLE-GROUP');
    expect(sap?.detail).toBe('Not in the SAP flow yet');
  });

  it('says who approved a stage that is done, taking the latest approval after a return', () => {
    const events = [
      eventRow(1),
      eventRow(2, { eventType: 'RESPONSIBLE_APPROVED', actor: 'first@example.test', occurredAtUtc: '2026-11-17T10:00:00.000Z' }),
      eventRow(3, { eventType: 'RETURNED', actor: 'later@example.test' }),
      eventRow(4, { eventType: 'RESPONSIBLE_APPROVED', actor: 'second@example.test', occurredAtUtc: '2026-11-18T08:15:00.000Z' }),
    ];
    const [, responsible, accountable] = steps({ requestStatus: 'PENDING_ACCOUNTABLE' }, events)?.steps ?? [];
    expect(responsible?.detail).toBe('second@example.test · 18 Nov, 08:15');
    expect(accountable?.detail).toBe('SYN-ACCOUNTABLE-GROUP');
  });

  it('falls back to the group when a done stage has no approval on record', () => {
    const [, responsible] = steps({ requestStatus: 'PENDING_ACCOUNTABLE' }, [eventRow(1)])?.steps ?? [];
    expect(responsible?.detail).toBe('SYN-RESPONSIBLE-GROUP');
  });

  it('says gold\'s SAP wording with a capital letter, once it has some', () => {
    const sap = steps({ requestStatus: 'APPROVED', sapSyncStatus: 'Submitted' })?.steps.at(-1);
    expect(sap?.detail).toBe('In an EVOLVE file');
    expect(steps({ requestStatus: 'APPROVED', sapSyncStatus: 'PendingSAP' })?.steps.at(-1)?.detail).toBe('Waiting for SAP');
  });
});
