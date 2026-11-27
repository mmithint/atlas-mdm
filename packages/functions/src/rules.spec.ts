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

import { checkResults, checkRuleId, ROW_READERS, runListRules, runRuleDefinition, runRuleResults } from './rules.js';

const ID = '11111111-2222-3333-4444-555555555555';
function jwt(claims: Record<string, unknown>): string {
  const part = (v: unknown) => Buffer.from(JSON.stringify(v), 'utf8').toString('base64url');
  return `${part({ alg: 'none' })}.${part(claims)}.sig`;
}
const TOKEN = jwt({ sub: `/eid1/c/pub/t/T/a/A/workspaces/W/projects/P/users/${ID}` });
const getSqlToken = () => 'sql-token';
const EMAIL = 'reader.person@example.test';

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

beforeEach(() => {
  openPool.mockReset();
  vi.spyOn(console, 'log').mockImplementation(() => undefined);
  vi.spyOn(console, 'error').mockImplementation(() => undefined);
});

describe('input checks', () => {
  it('a rule id is a short plain identifier', () => {
    expect(checkRuleId(' SYN_HTRT_FIRED ')).toBe('SYN_HTRT_FIRED');
    expect(checkRuleId('HR-01.v2')).toBe('HR-01.v2');
    for (const bad of ['', 'a b', "x';--", 'x'.repeat(65), 7 as unknown as string]) expect(() => checkRuleId(bad)).toThrow();
  });

  it('results: run id as text (empty or 0 = latest), population word, paging limits', () => {
    const base = { ruleId: 'R', runId: '', population: '', offset: 0, pageSize: 50 };
    expect(checkResults(base)).toEqual({ ruleId: 'R', runId: null, population: 'ALL', offset: 0, pageSize: 50 });
    expect(checkResults({ ...base, runId: '0' }).runId).toBeNull();
    expect(checkResults({ ...base, runId: '-900911', population: 'pov_heater' })).toMatchObject({ runId: '-900911', population: 'POV_HEATER' });
    expect(checkResults({ ...base, runId: '9223372036854775807' }).runId).toBe('9223372036854775807');
    for (const bad of [{ runId: '1.5' }, { runId: 'abc' }, { population: 'SOME' }, { offset: -1 }, { pageSize: 0 }, { pageSize: 201 }]) {
      expect(() => checkResults({ ...base, ...bad })).toThrow();
    }
  });
});

describe('row readers', () => {
  it('bigint ids come back as text, flags as booleans, dates as ISO text', () => {
    const row = ROW_READERS.catalogRow({ rule_id: 'R', catalog_status: 'PUBLISHED', has_draft: 1, last_run_id: BigInt(-5), valid_run_id: '-4', result_count: 3, tested_at_utc: new Date('2026-11-21T02:00:00Z') });
    expect(row).toMatchObject({ ruleId: 'R', hasDraft: true, lastRunId: '-5', validRunId: '-4', resultCount: 3, testedAtUtc: '2026-11-21T02:00:00.000Z', requestsCreated: null });
    expect(Object.keys(row)).toHaveLength(28);
    expect(Object.keys(ROW_READERS.versionRow({}))).toHaveLength(31); // MIG-9: + test_check_status, test_check_message, fixture_status
    expect(Object.keys(ROW_READERS.runRow({}))).toHaveLength(17);
    expect(Object.keys(ROW_READERS.resultRow({}))).toHaveLength(22);
  });
});

describe('listRules', () => {
  it('refuses a caller who is not signed in before touching the database', async () => {
    const r = await runListRules(undefined, getSqlToken);
    expect(r.status).toBe('NOT_AUTHENTICATED');
    expect(r.rules).toEqual([]);
    expect(openPool).not.toHaveBeenCalled();
  });

  it('runs the catalogue procedure as the caller and maps both sets', async () => {
    const calls = makePool({
      'app.usp_rule_catalog': {
        recordsets: [
          [{ rules_source: 'DEV', can_edit_rules: false, can_publish_rules: true, can_run_rules: 0 }],
          [{ rule_id: 'SYN_A', catalog_status: 'PUBLISHED', shown_version: 1, severity: 'ERROR' }, { rule_id: 'SYN_B', catalog_status: 'DRAFT' }],
        ],
      },
    });
    const r = await runListRules(TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, rulesSource: 'DEV', canEditRules: false, canPublishRules: true, canRunRules: false });
    expect(r.rules.map((x) => x.ruleId)).toEqual(['SYN_A', 'SYN_B']);
    expect(business(calls)).toEqual([{ proc: 'app.usp_rule_catalog', inputs: { actor_email: EMAIL } }]);
  });
});

describe('getRuleDefinition', () => {
  it('version 0 asks for the version in force; a bad id never reaches the database', async () => {
    const calls = makePool({
      'app.usp_rule_get': {
        recordsets: [
          [{ rule_id: 'SYN_A', rule_version: 2, query_text: 'SELECT 1', is_in_force: true, test_is_current: 0, rules_source: 'DEV' }],
          [{ entity_type: 'EQUIPMENT', class_code: '*' }],
          [{ rule_version: 2, status: 'PUBLISHED', is_in_force: 1 }, { rule_version: 1, status: 'RETIRED', is_in_force: 0 }],
          [{ run_id: '-1', run_status: 'SUCCEEDED', result_count: 20 }],
        ],
      },
    });
    const r = await runRuleDefinition('SYN_A', 0, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, found: true });
    expect(r.version).toMatchObject({ ruleVersion: 2, queryText: 'SELECT 1', isInForce: true, testIsCurrent: false, rulesSource: 'DEV' });
    expect(r.classes).toEqual([{ entityType: 'EQUIPMENT', classCode: '*' }]);
    expect(r.versions.map((v) => [v.ruleVersion, v.isInForce])).toEqual([[2, true], [1, false]]);
    expect(r.runs[0]).toMatchObject({ runId: '-1', resultCount: 20, notProcessed: 0 });
    // MIG-7: sets 5 and 6 (none in this answer): no rights, no fixtures
    expect(r.rights).toEqual({ mayEdit: false, mayPreview: false, mayPublish: false, isAdmin: false, openDraftVersion: null });
    expect(r.fixtures).toEqual([]);
    expect(business(calls)[0]?.inputs).toEqual({ actor_email: EMAIL, rule_id: 'SYN_A', rule_version: null });

    openPool.mockReset();
    const bad = await runRuleDefinition('no such rule!', 0, TOKEN, getSqlToken);
    expect(bad.status).toBe('INVALID');
    expect(bad.error).toMatch(/rule id/);
    expect(openPool).not.toHaveBeenCalled();
  });

  it('MIG-9: maps the test check columns and the fixtures in the data engineer shape (set 6)', async () => {
    makePool({
      'app.usp_rule_get': {
        recordsets: [
          [{ rule_id: 'SYN_A', rule_version: 1, status: 'TESTED', test_check_status: 'PASSED', test_check_message: null, fixture_status: 'FAILED' }],
          [],
          [],
          [],
          [{ may_edit: 1, may_preview: 1, may_publish: 0, is_admin: 0, open_draft_version: 1 }],
          [
            { entity_type: 'EQUIPMENT', atlas_entity_id: 45, expected_outcome: 'VIOLATES', note: 'must be flagged' },
            { entity_type: 'EQUIPMENT', atlas_entity_id: 46, expected_outcome: 'PASSES', note: null },
          ],
        ],
      },
    });
    const r = await runRuleDefinition('SYN_A', 1, TOKEN, getSqlToken);
    expect(r.version).toMatchObject({ testCheckStatus: 'PASSED', testCheckMessage: null, fixtureStatus: 'FAILED' });
    expect(r.fixtures).toEqual([
      { entityType: 'EQUIPMENT', atlasEntityId: 45, expectedOutcome: 'VIOLATES', note: 'must be flagged' },
      { entityType: 'EQUIPMENT', atlasEntityId: 46, expectedOutcome: 'PASSES', note: null },
    ]);
    expect(r.rights).toMatchObject({ mayEdit: true, openDraftVersion: 1 });
  });

  it('passes a refusal through with its number', async () => {
    makePool({ 'app.usp_rule_get': refusal(50260, 'There is no rule with that id.') });
    const r = await runRuleDefinition('SYN_X', 3, TOKEN, getSqlToken);
    expect(r).toMatchObject({ status: 'REFUSED', errorCode: 50260, found: false, version: null });
  });
});

describe('getRuleResults', () => {
  it('sends the checked inputs and maps the head and the page', async () => {
    const calls = makePool({
      'app.usp_rule_results': {
        recordsets: [
          [{ run_id: '-1', rule_id: 'SYN_A', rule_version: 1, run_status: 'SUCCEEDED', total_rows: 51, has_more: true }],
          [{ result_id: '-3', entity_type: 'EQUIPMENT', atlas_entity_id: -45, in_heater_population: 1, outcome: 'CREATED', request_id: 12, request_ref: 'CR-000012' }],
        ],
      },
    });
    const r = await runRuleResults({ ruleId: 'SYN_A', runId: '', population: 'POV_HEATER', offset: 50, pageSize: 50 }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, runId: '-1', totalRows: 51, hasMore: true });
    expect(r.rows[0]).toMatchObject({ resultId: '-3', atlasEntityId: -45, inHeaterPopulation: true, outcome: 'CREATED', requestRef: 'CR-000012' });
    expect(business(calls)[0]?.inputs).toEqual({ actor_email: EMAIL, rule_id: 'SYN_A', run_id: null, population: 'POV_HEATER', offset: 50, page_size: 50 });
  });

  it('a rule that never ran: no run id and no rows, not an error', async () => {
    makePool({ 'app.usp_rule_results': { recordsets: [[{ run_id: null, rule_id: 'SYN_W', total_rows: 0, has_more: false }], []] } });
    const r = await runRuleResults({ ruleId: 'SYN_W', runId: '', population: 'ALL', offset: 0, pageSize: 50 }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, runId: null, totalRows: 0, rows: [] });
  });

  it('refuses bad paging before touching the database', async () => {
    const r = await runRuleResults({ ruleId: 'SYN_A', runId: '', population: 'ALL', offset: 0, pageSize: 500 }, TOKEN, getSqlToken);
    expect(r.status).toBe('INVALID');
    expect(openPool).not.toHaveBeenCalled();
  });
});
