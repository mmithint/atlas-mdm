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

import { runHomeSummary } from './home.js';

const ID = '11111111-2222-3333-4444-555555555555';
function jwt(claims: Record<string, unknown>): string {
  const part = (v: unknown) => Buffer.from(JSON.stringify(v), 'utf8').toString('base64url');
  return `${part({ alg: 'none' })}.${part(claims)}.sig`;
}
const TOKEN = jwt({ sub: `/eid1/c/pub/t/T/a/A/workspaces/W/projects/P/users/${ID}` });
const getSqlToken = () => 'sql-token';
const EMAIL = 'home.person@example.test';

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

const SUMMARY_ROW = {
  awaiting_export_count: 6,
  population_code: 'POV_HEATER',
  heater_count: 60,
  rules_in_force: 0,
  heaters_attention: 0,
  heaters_clean: null,
  open_violations: 0,
  open_errors: 0,
  open_warnings: 0,
  verified_avg_pct: 12.5,
  heaters_visited: 3,
  last_run_id: null,
  last_run_status: null,
  last_run_at_utc: null,
  last_run_result_count: null,
  open_requests: 14,
  open_responsible: 8,
  open_accountable: 4,
  open_returned: 2,
  open_over_7_days: 1,
  cycle_count: 0,
  cycle_avg_days: null,
  cycle_within_7_pct: null,
};

describe('runHomeSummary', () => {
  beforeEach(() => openPool.mockReset());

  it('runs the one procedure as the verified caller and maps both sets', async () => {
    const calls = makePool({
      'app.usp_home_summary': {
        recordsets: [
          [{ responsible_count: 8, accountable_count: 4, returned_count: 0, in_sap_flow_count: 6, closed_count: 1, rejected_count: 0, mine_count: 2 }],
          [SUMMARY_ROW],
        ],
      },
    });
    const r = await runHomeSummary(TOKEN, getSqlToken);
    expect(r.ok).toBe(true);
    const home = calls.filter((c) => c.proc === 'app.usp_home_summary');
    expect(home).toHaveLength(1);
    expect(home[0]?.inputs['actor_email']).toBe(EMAIL);
    expect(r.myWork).toEqual({ responsible: 8, accountable: 4, returned: 0, mine: 2 });
    expect(r.summary?.heatersClean).toBeNull();
    expect(r.summary?.verifiedAvgPct).toBe(12.5);
    expect(r.summary?.openRequests).toBe(14);
    expect(r.summary?.cycleAvgDays).toBeNull();
    expect(r.summary?.lastRunStatus).toBeNull();
  });

  it('passes a refusal through with its number', async () => {
    makePool({ 'app.usp_home_summary': Object.assign(new Error('Home is shown to a registered person.'), { number: 50881 }) });
    const r = await runHomeSummary(TOKEN, getSqlToken);
    expect(r.ok).toBe(false);
    expect(r.errorCode).toBe(50881);
    expect(r.myWork).toBeNull();
    expect(r.summary).toBeNull();
  });

  it('refuses without a token and runs nothing', async () => {
    const calls = makePool({});
    const r = await runHomeSummary(null, getSqlToken);
    expect(r.status).toBe('NOT_AUTHENTICATED');
    expect(calls).toHaveLength(0);
  });
});
