import { describe, expect, it } from 'vitest';

import {
  EMPTY_FORM,
  TOKENS,
  classesProblem,
  draftArguments,
  draftProblem,
  fixturesJson,
  lineDiff,
  parseClasses,
  parseIds,
  wouldBeLabel,
  type DraftForm,
} from './rule-editor-model';

const FORM: DraftForm = {
  ...EMPTY_FORM,
  ruleId: 'htrt_fired',
  ruleName: 'Heater treaters must be fired',
  queryText: 'SELECT 1',
  ownerGroup: 'DataQualityOwner',
  classes: 'heater_treater, HEATER',
  badIds: '45, 90',
  goodIds: '1',
  changeReason: 'First version',
};

describe('rule editor model', () => {
  it('lists the 15 tokens of the rule contract', () => {
    expect(TOKENS).toHaveLength(15);
    expect(TOKENS.map((t) => t.token)).toContain('{DATA_CORRECTION}');
  });

  it('reads classes and fixtures as the author types them', () => {
    expect(parseClasses(' heater, HEATER;vessel ')).toEqual(['HEATER', 'VESSEL']);
    expect(classesProblem([])).toMatch(/at least one/);
    expect(classesProblem(['X'.repeat(21)])).toMatch(/longer than 20/);
    expect(parseIds('-45, -90 -45')).toEqual([-45, -90]);
    expect(parseIds('')).toEqual([]);
    expect(parseIds('-45, abc')).toBeNull();
    expect(fixturesJson([], [])).toBe('');
    expect(JSON.parse(fixturesJson([45], [1]))).toEqual([
      { entity_type: 'EQUIPMENT', atlas_entity_id: 45, expected_outcome: 'VIOLATES', note: null },
      { entity_type: 'EQUIPMENT', atlas_entity_id: 1, expected_outcome: 'PASSES', note: null },
    ]);
    expect(JSON.parse(fixturesJson([7], [], 'FLOC'))).toEqual([{ entity_type: 'FLOC', atlas_entity_id: 7, expected_outcome: 'VIOLATES', note: null }]);
  });

  it('names the first thing that stops a save, and builds the save arguments', () => {
    expect(draftProblem(FORM)).toBeNull();
    expect(draftProblem({ ...FORM, ruleId: 'bad id' })).toMatch(/rule id/);
    expect(draftProblem({ ...FORM, queryText: ' ' })).toMatch(/query/);
    expect(draftProblem({ ...FORM, badIds: 'x' })).toMatch(/ATLAS ids/);
    expect(draftProblem({ ...FORM, changeReason: '' })).toMatch(/why/);
    const a = draftArguments(FORM, true);
    expect(a).toMatchObject({ isNew: 1, ruleId: 'HTRT_FIRED', classesJson: '["HEATER_TREATER","HEATER"]' });
    expect(JSON.parse(a.fixturesJson)).toHaveLength(3);
    expect(draftArguments(FORM, false).isNew).toBe(0);
  });

  it('diffs two queries line by line', () => {
    const d = lineDiff('SELECT a\nFROM {EQUIPMENT}\nWHERE x = 1', 'SELECT a\nFROM {EQUIPMENT}\nWHERE x = 2\nAND y = 3');
    expect(d.filter((l) => l.kind === 'same').map((l) => l.text)).toEqual(['SELECT a', 'FROM {EQUIPMENT}']);
    expect(d.filter((l) => l.kind === 'removed').map((l) => l.text)).toEqual(['WHERE x = 1']);
    expect(d.filter((l) => l.kind === 'added').map((l) => l.text)).toEqual(['WHERE x = 2', 'AND y = 3']);
    expect(lineDiff('a', 'a').every((l) => l.kind === 'same')).toBe(true);
  });

  it('words every preview outcome', () => {
    expect(wouldBeLabel('CREATED')).toBe('New request');
    expect(wouldBeLabel('REJECTION_MEMORY')).toBe('Rejected before');
    expect(wouldBeLabel('NOT_CHECKED')).toMatch(/200/);
    expect(wouldBeLabel(null)).toBe('Unknown');
  });
});
