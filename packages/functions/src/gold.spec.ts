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

import { checkMaxEvents, checkSimulate, runGoldStatus, runRefreshGoldStatus, runRetryApply, runSimulateGoldEvent } from './gold.js';

const ID = '11111111-2222-3333-4444-555555555555';
function jwt(claims: Record<string, unknown>): string {
  const part = (v: unknown) => Buffer.from(JSON.stringify(v), 'utf8').toString('base64url');
  return `${part({ alg: 'none' })}.${part(claims)}.sig`;
}
const TOKEN = jwt({ sub: `/eid1/c/pub/t/T/a/A/workspaces/W/projects/P/users/${ID}` });
const getSqlToken = () => 'sql-token';
const EMAIL = 'admin.person@example.test';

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
  it('0 events means the default batch; a range otherwise', () => {
    expect(checkMaxEvents(0)).toBeNull();
    expect(checkMaxEvents(50)).toBe(50);
    expect(() => checkMaxEvents(-1)).toThrow();
    expect(() => checkMaxEvents(100_001)).toThrow();
    expect(() => checkMaxEvents(1.5)).toThrow();
  });

  it('a simulated event names a request and one of the five event types', () => {
    expect(checkSimulate({ requestId: 7, eventType: ' sap_mismatch ', sapValue: ' X ' })).toEqual({ requestId: 7, eventType: 'SAP_MISMATCH', sapValue: 'X' });
    expect(checkSimulate({ requestId: 7, eventType: 'SUBMITTED', sapValue: '' }).sapValue).toBeNull();
    expect(() => checkSimulate({ requestId: 7, eventType: 'APPLIED', sapValue: '' })).toThrow();
    expect(() => checkSimulate({ requestId: 0, eventType: 'SUBMITTED', sapValue: '' })).toThrow();
    expect(() => checkSimulate({ requestId: 7, eventType: 'SUBMITTED', sapValue: 'x'.repeat(401) })).toThrow();
  });
});

describe('the calls', () => {
  it('refreshGoldStatus runs the ingest as the caller and returns its row', async () => {
    const calls = makePool({
      'app.usp_ingest_gold_events': { recordset: [{ source_key: 'DEV', events_read: 3, last_event_id: 42, status_changes: 2, duplicates: 1, unknown_requests: 0 }] },
    });
    const answer = await runRefreshGoldStatus(0, TOKEN, getSqlToken);
    expect(answer).toMatchObject({ ok: true, sourceKey: 'DEV', eventsRead: 3, lastEventId: 42, statusChanges: 2, duplicates: 1 });
    expect(business(calls)).toEqual([{ proc: 'app.usp_ingest_gold_events', inputs: { actor: EMAIL, max_events: null, emit_result: 1 } }]);
  });

  it('a non-admin is refused by the procedure, and the answer says so', async () => {
    makePool({ 'app.usp_ingest_gold_events': refusal(50241, 'Only the pipeline (system:...) or an admin may read the gold events.') });
    const answer = await runRefreshGoldStatus(0, TOKEN, getSqlToken);
    expect(answer).toMatchObject({ ok: false, status: 'REFUSED', errorCode: 50241, eventsRead: 0 });
  });

  it('retryApply calls the admin wrapper with the request and the caller', async () => {
    const calls = makePool({
      'app.usp_request_retry_apply': { recordset: [{ request_id: 9, outcome: 'APPLIED', sync_status: 'PendingSAP', new_status: 'APPLIED', build_run_id: 5, message: null }] },
    });
    const answer = await runRetryApply(9, TOKEN, getSqlToken);
    expect(answer).toMatchObject({ ok: true, outcome: 'APPLIED', newStatus: 'APPLIED', buildRunId: 5 });
    expect(business(calls)[0]).toEqual({ proc: 'app.usp_request_retry_apply', inputs: { request_id: '9', actor_email: EMAIL, emit_result: 1 } });
    expect((await runRetryApply(0, TOKEN, getSqlToken)).status).toBe('INVALID');
  });

  it('getGoldStatus reads the three result sets', async () => {
    makePool({
      'app.usp_gold_status': {
        recordsets: [
          [{ gold_source: 'DEV', gold_source_setting: 'DEV', l1_views: 20, l1_on_mirror: 20, l1_on_gold: 0, pending_events: 4, approved_not_applied: 1, last_ingest_at_utc: null }],
          [{ source_key: 'DEV', last_event_id: 10, events_ingested: 10, updated_by: 'system:pipeline', updated_at_utc: null }],
          [{ build_run_id: 3, mode: 'REQUEST', change_request_id: 9, status: 'SUCCEEDED', changes_applied: 1, changes_stale: 0, error_message: null }],
        ],
      },
    });
    const answer = await runGoldStatus(TOKEN, getSqlToken);
    expect(answer).toMatchObject({ ok: true, goldSource: 'DEV', l1OnMirror: 20, pendingEvents: 4, approvedNotApplied: 1 });
    expect(answer.watermarks).toEqual([{ sourceKey: 'DEV', lastEventId: 10, eventsIngested: 10, updatedBy: 'system:pipeline', updatedAtUtc: null }]);
    expect(answer.buildRuns[0]).toMatchObject({ buildRunId: 3, runStatus: 'SUCCEEDED', changeRequestId: 9 });
  });

  it('simulateGoldEvent passes the checked input to the procedure', async () => {
    const calls = makePool({ 'app.usp_gold_simulate_event': { recordset: [{ event_id: 77, build_run_id: 8, event_type: 'SUBMITTED', request_id: 9 }] } });
    const answer = await runSimulateGoldEvent({ requestId: 9, eventType: 'submitted', sapValue: '' }, TOKEN, getSqlToken);
    expect(answer).toMatchObject({ ok: true, eventId: 77, eventType: 'SUBMITTED' });
    expect(business(calls)[0]?.inputs).toEqual({ actor_email: EMAIL, request_id: '9', event_type: 'SUBMITTED', sap_value: null, emit_result: 1 });
  });

  it('nobody signed in: nothing is sent', async () => {
    const calls = makePool({});
    expect((await runGoldStatus(null, getSqlToken)).status).toBe('NOT_AUTHENTICATED');
    expect(calls).toEqual([]);
  });
});
