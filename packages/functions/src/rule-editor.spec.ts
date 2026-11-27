import { beforeEach, describe, expect, it, vi } from 'vitest';

const { openPool } = vi.hoisted(() => ({ openPool: vi.fn() }));

vi.mock('./sql.js', () => ({
  openPool,
  describeSqlError: (err: unknown) => ({
    number: (err as { number?: number } | null)?.number ?? null,
    message: err instanceof Error ? err.message : String(err),
    hint: null,
  }),
}));

import {
  checkChanges,
  checkDraft,
  EDITOR_READERS,
  runPreviewRule,
  runPublishRule,
  runRetireRule,
  runRulesNow,
  runSaveRuleDraft,
  runTestRule,
  runValidateChanges,
  type DraftInput,
} from './rule-editor.js';

const ID = '11111111-2222-3333-4444-555555555555';
function jwt(claims: Record<string, unknown>): string {
  const part = (v: unknown) => Buffer.from(JSON.stringify(v), 'utf8').toString('base64url');
  return `${part({ alg: 'none' })}.${part(claims)}.sig`;
}
const TOKEN = jwt({ sub: `/eid1/c/pub/t/T/a/A/workspaces/W/projects/P/users/${ID}` });
const getSqlToken = () => 'sql-token';
const EMAIL = 'author.person@example.test';

interface Call {
  proc: string;
  inputs: Record<string, unknown>;
}

function makePool(answers: Record<string, unknown>) {
  const calls: Call[] = [];
  const all: Record<string, unknown> = { 'app.usp_identity_resolve': { recordset: [{ user_email: EMAIL }] }, ...answers };
  const pool = {
    request() {
      const inputs: Record<string, unknown> = {};
      const req = {
        input(name: string, _type: unknown, value: unknown) {
          inputs[name] = value;
          return req;
        },
        async execute(proc: string) {
          calls.push({ proc, inputs });
          const answer = all[proc];
          if (answer instanceof Error) throw answer;
          if (answer === undefined) throw new Error(`no answer set for ${proc}`);
          return answer;
        },
      };
      return req;
    },
    close: vi.fn().mockResolvedValue(undefined),
  };
  openPool.mockResolvedValue(pool);
  return calls;
}

const business = (calls: Call[]) => calls.filter((c) => c.proc !== 'app.usp_identity_resolve');
const refusal = (number: number, message: string) => Object.assign(new Error(message), { number });

const DRAFT: DraftInput = {
  isNew: 1,
  ruleId: 'htrt_fired',
  ruleName: 'Heater treaters must be fired',
  description: 'A heater treater marked UNFIRED should be FIRED.',
  entityType: 'equipment',
  severity: 'error',
  requestMode: 'create_request',
  queryText: 'SELECT 1 AS x FROM {EQUIPMENT} AS e',
  ownerGroup: 'DataQualityOwner',
  resolutionGroup: '',
  classesJson: '["heater_treater"]',
  changeReason: 'First version',
  fixturesJson: '[{"entity_type": "EQUIPMENT", "atlas_entity_id": 45, "expected_outcome": "VIOLATES", "note": null}]',
};

beforeEach(() => {
  openPool.mockReset();
});

describe('checkDraft', () => {
  it('normalises the words, the id and the classes', () => {
    const d = checkDraft(DRAFT);
    expect(d).toMatchObject({
      isNew: true,
      ruleId: 'HTRT_FIRED',
      entityType: 'EQUIPMENT',
      severity: 'ERROR',
      requestMode: 'CREATE_REQUEST',
      resolutionGroup: null,
      classesJson: '["HEATER_TREATER"]',
    });
    expect(d.fixturesJson).toContain('VIOLATES');
    expect(checkDraft({ ...DRAFT, fixturesJson: '' }).fixturesJson).toBeNull();
  });

  it('refuses bad shapes before anything is sent', () => {
    expect(() => checkDraft({ ...DRAFT, ruleId: 'bad id!' })).toThrow(/rule id/);
    expect(() => checkDraft({ ...DRAFT, severity: 'HIGH' })).toThrow(/severity/i);
    expect(() => checkDraft({ ...DRAFT, classesJson: '[]' })).toThrow(/classes/);
    expect(() => checkDraft({ ...DRAFT, classesJson: 'HEATER' })).toThrow(/JSON/);
    expect(() => checkDraft({ ...DRAFT, fixturesJson: '[{"atlas_entity_id": 45, "expected_outcome": "MAYBE"}]' })).toThrow(/VIOLATES or PASSES/);
    expect(() => checkDraft({ ...DRAFT, fixturesJson: '[{"atlas_entity_id": 45, "expect": "BAD"}]' })).toThrow(/VIOLATES or PASSES/);
    expect(() => checkDraft({ ...DRAFT, fixturesJson: '[{"entity_type": "PUMP", "atlas_entity_id": 45, "expected_outcome": "PASSES"}]' })).toThrow(/VIOLATES or PASSES/);
    expect(() => checkDraft({ ...DRAFT, queryText: '' })).toThrow(/query/);
    expect(() => checkDraft({ ...DRAFT, queryText: 'x'.repeat(8001) })).toThrow(/8000/);
    expect(() => checkDraft({ ...DRAFT, isNew: 2 })).toThrow(/isNew/);
  });
});

describe('checkChanges', () => {
  it('takes 1 to 50 changes that name an ATLAS id', () => {
    expect(checkChanges('[{"atlas_entity_id": -1, "new_value": "X"}]')).toContain('-1');
    expect(() => checkChanges('[]')).toThrow(/1 to 50/);
    expect(() => checkChanges('[{"new_value": "X"}]')).toThrow(/ATLAS id/);
    expect(() => checkChanges('{')).toThrow(/JSON/);
  });
});

describe('saveRuleDraft', () => {
  it('sends the checked draft and reads the answer', async () => {
    const calls = makePool({ 'app.usp_rule_save_draft': { recordset: [{ rule_id: 'HTRT_FIRED', rule_version: 1, status: 'DRAFT' }] } });
    const r = await runSaveRuleDraft(DRAFT, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, ruleId: 'HTRT_FIRED', ruleVersion: 1, ruleStatus: 'DRAFT' });
    expect(business(calls)[0]?.inputs).toMatchObject({
      actor_email: EMAIL,
      is_new: true,
      rule_id: 'HTRT_FIRED',
      classes_json: '["HEATER_TREATER"]',
      resolution_group: null,
      emit_result: 1,
    });
  });

  it('passes a refusal through with its number', async () => {
    makePool({ 'app.usp_rule_save_draft': refusal(50271, 'Only a member of the rule owner group may edit it.') });
    const r = await runSaveRuleDraft(DRAFT, TOKEN, getSqlToken);
    expect(r).toMatchObject({ status: 'REFUSED', errorCode: 50271, ruleVersion: null });
  });
});

describe('testRule and previewRule', () => {
  it('maps the test summary and its sample rows', async () => {
    makePool({
      'app.usp_rule_test': {
        recordsets: [
          [{ run_id: '-7', status: 'FAILED', row_count: 2, duration_ms: 40, error_message: 'The test found problems: 1 known-bad object(s) were not found.' }],
          [{ entity_type: 'EQUIPMENT', atlas_entity_id: -45, target_table: 'equipment_characteristic', characteristic_name: 'VE_FIRED_OR_UNFIRED', proposed_value: 'FIRED' }],
        ],
      },
    });
    const r = await runTestRule('htrt_fired', 1, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, runId: '-7', testStatus: 'FAILED', rowCount: 2 });
    expect(r.testMessage).toMatch(/known-bad/);
    expect(r.rows[0]).toMatchObject({ atlasEntityId: -45, proposedValue: 'FIRED', columnName: null });
  });

  it('refuses a version below 1 without a call', async () => {
    const r = await runTestRule('HTRT_FIRED', 0, TOKEN, getSqlToken);
    expect(r.status).toBe('INVALID');
    expect(openPool).not.toHaveBeenCalled();
  });

  it('maps the preview counts and the would-be outcome of each row', async () => {
    makePool({
      'app.usp_rule_preview': {
        recordsets: [
          [{ rule_id: 'HTRT_FIRED', rule_version: 2, request_mode: 'CREATE_REQUEST', row_count: 3, checked: 3, would_create: 1, would_need_value: 0, duplicates: 1, rejected_before: 1, blocked: 0, cannot_request: 0, errors: 0, error_message: null }],
          [
            { entity_type: 'EQUIPMENT', atlas_entity_id: -45, target_code: 'C:HEATER_TREATER:VE_FIRED_OR_UNFIRED', would_be: 'CREATED' },
            { entity_type: 'EQUIPMENT', atlas_entity_id: -90, would_be: 'DUPLICATE_SUPPRESSED', request_ref: 'CR-000012' },
          ],
        ],
      },
    });
    const r = await runPreviewRule('HTRT_FIRED', 2, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, rowCount: 3, wouldCreate: 1, duplicates: 1, rejectedBefore: 1, previewError: null });
    expect(r.rows.map((x) => x.wouldBe)).toEqual(['CREATED', 'DUPLICATE_SUPPRESSED']);
    expect(r.rows[1]?.requestRef).toBe('CR-000012');
  });
});

describe('publishRule, retireRule, runRulesNow, validateChanges', () => {
  it('publishes and answers the outcome', async () => {
    const calls = makePool({ 'app.usp_rule_publish': { recordset: [{ outcome: 'ALREADY_PUBLISHED' }] } });
    const r = await runPublishRule('HTRT_FIRED', 2, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, outcome: 'ALREADY_PUBLISHED' });
    expect(business(calls)[0]?.inputs).toMatchObject({ rule_id: 'HTRT_FIRED', rule_version: 2 });
  });

  it('needs a reason to retire', async () => {
    const r = await runRetireRule('HTRT_FIRED', '  ', TOKEN, getSqlToken);
    expect(r.status).toBe('INVALID');
    makePool({ 'app.usp_rule_retire': { recordset: [{ rule_version: 2 }] } });
    expect(await runRetireRule('HTRT_FIRED', 'Replaced by the class map rule', TOKEN, getSqlToken)).toMatchObject({ ok: true, ruleVersion: 2 });
  });

  it('runs every rule when no id is given', async () => {
    const calls = makePool({
      'app.usp_rules_run_now': { recordset: [{ run_id: '-3', rules_run: 4, rules_failed: 0, results: 51, requests_created: 20, requests_suppressed: 10 }] },
    });
    const r = await runRulesNow('', TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, runId: '-3', rulesRun: 4, requestsCreated: 20 });
    expect(business(calls)[0]?.inputs).toMatchObject({ rule_id: null });
  });

  it('passes the admin refusal of run now through', async () => {
    makePool({ 'app.usp_rules_run_now': refusal(50276, 'Only an admin may run the rules now.') });
    expect(await runRulesNow('HTRT_FIRED', TOKEN, getSqlToken)).toMatchObject({ status: 'REFUSED', errorCode: 50276, runId: null });
  });

  it('maps the advisory findings', async () => {
    makePool({
      'app.usp_request_validate': {
        recordset: [{ rule_id: 'HTRT_FIRED', rule_version: 2, rule_name: 'Heater treaters must be fired', severity: 'ERROR', atlas_entity_id: -45 }],
      },
    });
    const r = await runValidateChanges('[{"atlas_entity_id": -45, "entity_type": "EQUIPMENT"}]', TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true });
    expect(r.findings[0]).toMatchObject({ ruleId: 'HTRT_FIRED', severity: 'ERROR', atlasEntityId: -45 });
  });
});

describe('row readers', () => {
  it('keep missing columns as null', () => {
    expect(EDITOR_READERS.findingRow({ atlas_entity_id: -1 })).toMatchObject({ entityType: '', atlasEntityId: -1, note: null });
    expect(EDITOR_READERS.previewRow({})).toMatchObject({ wouldBe: null, targetCode: null });
    expect(EDITOR_READERS.validationRow({})).toMatchObject({ ruleId: '', severity: null });
  });
});
