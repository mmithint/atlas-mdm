import { describe, expect, it } from 'vitest';

import { blockingText, draftFromRequest, draftProblems, EMPTY_DRAFT, nameProblem, toSubmitInput, valuesOf, type Draft } from './new-field-model';

const READY: Draft = {
  ...EMPTY_DRAFT,
  name: 'syn_heat_source',
  description: 'Synthetic',
  classes: ['SYN_B', 'SYN_A'],
  valuesText: 'SYN_1\n\n  SYN_2  \n',
  justification: 'Synthetic reason',
};

const match = (over: Partial<Parameters<typeof blockingText>[0]>) => ({
  source: 'SAP',
  matchKind: 'EXACT',
  isBlocking: true,
  name: 'SYN_HEAT_SOURCE',
  description: null,
  className: null,
  classCount: null,
  requestId: null,
  requestRef: null,
  requestStatus: null,
  ...over,
});

describe('new field model', () => {
  it('name: SAP naming, 30 characters, upper case', () => {
    expect(nameProblem('')).not.toBeNull();
    expect(nameProblem('SYN-1')).toMatch(/letters, digits/);
    expect(nameProblem('S'.repeat(31))).toMatch(/30/);
    expect(nameProblem(' syn_ok ')).toBeNull();
  });

  it('values: one per line, blanks dropped', () => {
    expect(valuesOf('A\n\n B \r\nC')).toEqual(['A', 'B', 'C']);
  });

  it('a ready draft has no problem; each missing part is named', () => {
    expect(draftProblems(READY)).toEqual({});
    const p = draftProblems({ ...EMPTY_DRAFT });
    expect(Object.keys(p).sort()).toEqual(['classes', 'description', 'justification', 'name', 'values']);
  });

  it('drop-down values: longer than 70 and twice are refused; free entry needs none', () => {
    expect(draftProblems({ ...READY, valuesText: 'V'.repeat(71) })['values']).toMatch(/70/);
    expect(draftProblems({ ...READY, valuesText: 'A\na' })['values']).toMatch(/twice/);
    expect(draftProblems({ ...READY, inputType: 'FREE', valuesText: '' })).toEqual({});
  });

  it('a blocking match is a problem of the name (D-127); a close one is not', () => {
    expect(draftProblems(READY, [match({})])['name']).toMatch(/already exists in SAP/);
    expect(draftProblems(READY, [match({ source: 'REQUEST', requestRef: 'CR-9', requestStatus: 'APPROVED' })])['name']).toMatch(/CR-9 \(approved\)/);
    expect(draftProblems(READY, [match({ matchKind: 'CLOSE', isBlocking: false })])).toEqual({});
  });

  it('the submit input: upper-case name, sorted classes, values only for a drop-down', () => {
    const i = toSubmitInput(READY, null);
    expect(i).toMatchObject({ proposedName: 'SYN_HEAT_SOURCE', classesJson: '["SYN_A","SYN_B"]', valuesJson: '["SYN_1","SYN_2"]', requestId: 0 });
    expect(toSubmitInput({ ...READY, inputType: 'FREE' }, 5)).toMatchObject({ valuesJson: '', requestId: 5 });
  });

  it('a returned request comes back into the form (D-125)', () => {
    const d = draftFromRequest(
      {
        requestId: 5, requestRef: 'CR-5', requestStatus: 'RETURNED', objectType: 'FLOC', fieldKind: 'CHARACTERISTIC', proposedName: 'SYN_X',
        description: 'd', dataType: 'NUM', inputType: 'DROPDOWN', unit: 'kW', requirement: 'REQUIRED', justification: 'j', notes: null,
        sampleData: null, requestedBy: null, requestedAtUtc: null, canResend: true, isSentToGovernance: false,
      },
      [{ classCode: 'SYN_C', classDescription: null, inList: false }],
      ['A', 'B']
    );
    expect(d).toMatchObject({ objectType: 'FLOC', name: 'SYN_X', dataType: 'NUM', unit: 'kW', classes: ['SYN_C'], valuesText: 'A\nB', notes: '' });
  });
});
