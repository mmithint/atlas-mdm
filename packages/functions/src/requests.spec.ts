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
  checkBulkIds,
  checkCreate,
  runBulkApprove,
  runCancelRequest,
  runCreateRequest,
  runDecideRequest,
  runRequestChecks,
  runRequestEvidence,
  runResubmitRequest,
  ATLAS_ID_MAX,
  ATLAS_ID_MIN,
  TARGET_CODE,
  type CreateRequestInput,
} from './requests.js';

const ID = '11111111-2222-3333-4444-555555555555';
function jwt(claims: Record<string, unknown>): string {
  const part = (v: unknown) => Buffer.from(JSON.stringify(v), 'utf8').toString('base64url');
  return `${part({ alg: 'none' })}.${part(claims)}.sig`;
}
const TOKEN = jwt({ sub: `/eid1/c/pub/t/T/a/A/workspaces/W/projects/P/users/${ID}` });
const SQL_TOKEN = 'sql-token-value-that-must-never-be-logged';
const getSqlToken = () => SQL_TOKEN;
const EMAIL = 'real.person@example.test';

interface Call {
  proc: string;
  inputs: Record<string, unknown>;
}

/**
 * A stand-in for a connection pool. `answers` maps a procedure name to its result, or to an Error to throw.
 * The identity lookup answers with EMAIL unless `answers` says otherwise.
 */
function makePool(answers: Record<string, unknown>) {
  const calls: Call[] = [];
  const close = vi.fn().mockResolvedValue(undefined);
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
    close,
  };
  openPool.mockResolvedValue(pool);
  return { calls, close };
}

const refusal = (number: number, message: string) => Object.assign(new Error(message), { number });
const business = (calls: Call[]) => calls.filter((c) => c.proc !== 'app.usp_identity_resolve');

const create = (over: Partial<CreateRequestInput> = {}): CreateRequestInput => ({
  source: 'manual',
  entityType: 'equipment',
  atlasEntityId: -4,
  targetCode: ' F:MANUFACTURER ',
  oldValue: ' OLD MFR ',
  newValue: ' NEW MFR ',
  reason: 'nameplate says so',
  comment: '',
  evidenceJson: '',
  ...over,
});

beforeEach(() => {
  openPool.mockReset();
  vi.spyOn(console, 'log').mockImplementation(() => undefined);
  vi.spyOn(console, 'error').mockImplementation(() => undefined);
});

describe('input checks (types, sizes, words; never business rules)', () => {
  it('cleans a heater request: upper-case words, trimmed text, blanks as null', () => {
    expect(checkCreate(create())).toEqual({
      source: 'MANUAL',
      entityType: 'EQUIPMENT',
      atlasEntityId: -4,
      targetCode: 'F:MANUFACTURER',
      oldValue: 'OLD MFR',
      newValue: 'NEW MFR',
      reason: 'nameplate says so',
      comment: null,
      evidenceJson: null,
    });
  });

  it('accepts any int ATLAS id (negative ids are the mirror\'s synthetic rows) and every target kind', () => {
    for (const id of [ATLAS_ID_MIN, -1, 0, ATLAS_ID_MAX]) expect(checkCreate(create({ atlasEntityId: id })).atlasEntityId).toBe(id);
    for (const code of ['F:MANUFACTURER', 'H:equipment.model_number', 'C:*:FIRED_UNFIRED', 'C:SYN_CLASS:HEAT DUTY', 'K:SYN_CLASS']) {
      expect(TARGET_CODE.test(code)).toBe(true);
      expect(checkCreate(create({ targetCode: code })).targetCode).toBe(code);
    }
    expect(checkCreate(create({ entityType: 'floc', atlasEntityId: -1001 }))).toMatchObject({ entityType: 'FLOC', atlasEntityId: -1001 });
  });
  it.each<[string, Partial<CreateRequestInput>]>([
    ['a source the system alone may use', { source: 'BUSINESS_RULE' }],
    ['an unknown entity type', { entityType: 'ROOM' }],
    ['an id below the int range', { atlasEntityId: ATLAS_ID_MIN - 1 }],
    ['an id above the int range', { atlasEntityId: ATLAS_ID_MAX + 1 }],
    ['an id with decimals', { atlasEntityId: 1.5 }],
    ['an id that is text', { atlasEntityId: '4' as unknown as number }],
    ['no target', { targetCode: ' ' }],
    ['a target of an unknown kind', { targetCode: 'X:MANUFACTURER' }],
    ['a target with SQL in it', { targetCode: "F:MANUFACTURER'; DROP TABLE x" }],
    ['a target over 200 characters', { targetCode: 'F:' + 'x'.repeat(199) }],
    ['no new value', { newValue: '   ' }],
    ['no reason', { reason: '' }],
    ['a new value over 400 characters', { newValue: 'x'.repeat(401) }],
    ['a comment over 1000 characters', { comment: 'x'.repeat(1001) }],
    ['evidence over 4000 characters', { evidenceJson: 'x'.repeat(4001) }],
  ])('refuses %s', (_label, over) => {
    expect(() => checkCreate(create(over))).toThrow();
  });

  it('turns a list of request numbers into distinct numbers and refuses anything else', () => {
    expect(checkBulkIds(' 12, 7,12 ,')).toEqual([12, 7]);
    expect(() => checkBulkIds('')).toThrow();
    expect(() => checkBulkIds('1,abc')).toThrow(/not a request number/);
    expect(() => checkBulkIds('1;2')).toThrow();
    expect(() => checkBulkIds(Array.from({ length: 101 }, (_, i) => String(i + 1)).join(','))).toThrow(/At most 100/);
  });
});

describe('every function', () => {
  const callers = {
    createChangeRequest: (t: string | undefined) => runCreateRequest(create(), t, getSqlToken),
    decideRequest: (t: string | undefined) => runDecideRequest({ requestId: 5, decision: 'APPROVE', comment: '', expectedStatus: '', returnTo: '' }, t, getSqlToken),
    bulkApprove: (t: string | undefined) => runBulkApprove({ requestIds: '5,6', comment: '' }, t, getSqlToken),
    resubmitRequest: (t: string | undefined) => runResubmitRequest({ requestId: 5, newValue: '', comment: '' }, t, getSqlToken),
    cancelRequest: (t: string | undefined) => runCancelRequest({ requestId: 5, comment: '' }, t, getSqlToken),
    getRequestChecks: (t: string | undefined) => runRequestChecks(5, t, getSqlToken),
    getRequestEvidence: (t: string | undefined) => runRequestEvidence(5, t, getSqlToken),
  };

  it.each(Object.entries(callers))('%s refuses a caller who is not signed in, before touching the database', async (_name, call) => {
    for (const token of [undefined, 'not-a-token', jwt({ sub: 'no-user-id-here' })]) {
      const r = await call(token);
      expect(r).toMatchObject({ ok: false, status: 'NOT_AUTHENTICATED', userId: null });
      expect(r.error).toMatch(/not signed in/);
    }
    expect(openPool).not.toHaveBeenCalled();
  });

  it.each(Object.entries(callers))('%s answers NOT_REGISTERED (with the caller\'s id) when no person is linked, and runs nothing else', async (_name, call) => {
    const { calls, close } = makePool({ 'app.usp_identity_resolve': { recordset: [] } });
    const r = await call(TOKEN);
    expect(r).toMatchObject({ ok: false, status: 'NOT_REGISTERED', userId: ID });
    expect(business(calls)).toEqual([]);
    expect(close).toHaveBeenCalledTimes(1);
  });

  it.each(Object.entries(callers))('%s closes the connection and never puts the SQL token in an answer', async (_name, call) => {
    const { close } = makePool({});
    const r = await call(TOKEN); // no answer set for the business procedure: it fails
    expect(r.status).toBe('FAILED');
    expect(JSON.stringify(r)).not.toContain('sql-token-value');
    expect(close).toHaveBeenCalledTimes(1);
  });

  it('refuses bad input as INVALID without touching the database', async () => {
    const r = await runCreateRequest(create({ source: 'BUSINESS_RULE' }), TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: false, status: 'INVALID', requestId: null });
    expect(r.error).toMatch(/source/i);
    expect((await runDecideRequest({ requestId: 0, decision: 'APPROVE', comment: '', expectedStatus: '', returnTo: '' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runDecideRequest({ requestId: 5, decision: 'DELETE', comment: '', expectedStatus: '', returnTo: '' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runBulkApprove({ requestIds: '1,x', comment: '' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runRequestChecks(1.5, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect(openPool).not.toHaveBeenCalled();
  });

  it('returns a procedure\'s refusal as REFUSED with its own words and number (never thrown)', async () => {
    makePool({ 'app.usp_request_decide': refusal(50141, 'You are not an active member of the group for this stage (X).') });
    const r = await runDecideRequest({ requestId: 5, decision: 'APPROVE', comment: '', expectedStatus: '', returnTo: '' }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: false, status: 'REFUSED', errorCode: 50141, userId: ID, needsApply: false, apply: null });
    expect(r.error).toBe('You are not an active member of the group for this stage (X).');
  });

  it('returns anything else as FAILED with what went wrong', async () => {
    makePool({ 'app.usp_request_cancel': Object.assign(new Error('Login failed for user'), { number: 18456 }) });
    const r = await runCancelRequest({ requestId: 5, comment: '' }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: false, status: 'FAILED', errorCode: 18456 });
    expect(r.error).toContain('Could not withdraw the request (18456): Login failed for user');
  });

  it('keeps e-mail addresses out of the log', async () => {
    makePool({ 'app.usp_request_cancel': { recordset: [{ request_id: 5, request_ref: 'CR-000005', previous_status: 'RETURNED', new_status: 'CANCELLED' }] } });
    await runCancelRequest({ requestId: 5, comment: 'private comment' }, TOKEN, getSqlToken);
    const logged = [...vi.mocked(console.log).mock.calls, ...vi.mocked(console.error).mock.calls].flat().join(' ');
    expect(logged).not.toContain(EMAIL);
    expect(logged).not.toContain('private comment');
    expect(logged).not.toContain(ID);
  });
});

describe('createChangeRequest', () => {
  it('sends the person from the token, never from the browser, with cleaned values', async () => {
    const { calls } = makePool({
      'app.usp_request_create': {
        recordset: [{ request_id: '123', request_ref: 'CR-000123', outcome: 'CREATED', responsible_group: 'G-R', accountable_group: 'G-A' }],
      },
    });
    const r = await runCreateRequest(create({ comment: ' check ' }), TOKEN, getSqlToken);
    expect(calls[0]).toMatchObject({ proc: 'app.usp_identity_resolve', inputs: { external_id: ID } });
    expect(calls[1]).toEqual({
      proc: 'app.usp_request_create',
      inputs: {
        source_type: 'MANUAL',
        entity_type: 'EQUIPMENT',
        atlas_entity_id: -4,
        target_code: 'F:MANUFACTURER',
        reason: 'nameplate says so',
        requested_by: EMAIL,
        old_value: 'OLD MFR',
        new_value: 'NEW MFR',
        comment: 'check',
        evidence_json: null,
        emit_result: 1,
      },
    });
    expect(r).toMatchObject({
      ok: true,
      status: 'OK',
      error: null,
      errorCode: null,
      userId: ID,
      requestId: 123,
      requestRef: 'CR-000123',
      outcome: 'CREATED',
      responsibleGroup: 'G-R',
      accountableGroup: 'G-A',
    });
    for (const ms of [r.timing.connectMs, r.timing.queryMs, r.timing.totalMs]) expect(Number.isInteger(ms)).toBe(true);
  });

  it('passes a duplicate or a blocked request through as an answer, not an error', async () => {
    makePool({ 'app.usp_request_create': { recordset: [{ request_id: 9, request_ref: 'CR-000009', outcome: 'DUPLICATE_SUPPRESSED', responsible_group: 'G-R', accountable_group: 'G-A' }] } });
    const r = await runCreateRequest(create(), TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, outcome: 'DUPLICATE_SUPPRESSED', requestId: 9 });
  });

  it('sends a FLOC request by its ATLAS FLOC id', async () => {
    const { calls } = makePool({ 'app.usp_request_create': { recordset: [{ request_id: 2, request_ref: 'CR-000002', outcome: 'CREATED', responsible_group: 'a', accountable_group: 'b' }] } });
    await runCreateRequest(create({ entityType: 'FLOC', atlasEntityId: -1001, targetCode: 'F:FLOC_DESCRIPTION' }), TOKEN, getSqlToken);
    expect(calls[1]?.inputs).toMatchObject({ entity_type: 'FLOC', atlas_entity_id: -1001, target_code: 'F:FLOC_DESCRIPTION' });
  });
});

describe('decideRequest and the apply in gold', () => {
  const decided = (over: Record<string, unknown> = {}) => ({
    recordset: [{ request_id: 5, request_ref: 'CR-000005', decision: 'APPROVE', previous_status: 'PENDING_ACCOUNTABLE', new_status: 'APPROVED', stage: 'ACCOUNTABLE', needs_apply: true, ...over }],
  });
  const APPROVE = { requestId: 5, decision: 'APPROVE', comment: '', expectedStatus: '', returnTo: '' };

  it('a first-stage approval is only the decision: no apply is attempted', async () => {
    const { calls } = makePool({ 'app.usp_request_decide': decided({ new_status: 'PENDING_ACCOUNTABLE', stage: 'RESPONSIBLE', needs_apply: false }) });
    const r = await runDecideRequest({ requestId: 5, decision: 'approve', comment: ' ok ', expectedStatus: 'PENDING_RESPONSIBLE', returnTo: '' }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, newStatus: 'PENDING_ACCOUNTABLE', stage: 'RESPONSIBLE', needsApply: false, apply: null });
    expect(calls.map((c) => c.proc)).toEqual(['app.usp_identity_resolve', 'app.usp_request_decide']);
    expect(calls[1]?.inputs).toEqual({
      request_id: '5',
      actor_email: EMAIL,
      decision: 'APPROVE',
      comment: 'ok',
      expected_status: 'PENDING_RESPONSIBLE',
      return_recipient_type: null,
      return_recipient: null,
      emit_result: 1,
    });
  });

  it('a final approval then applies the change in gold, and the status is the apply\'s', async () => {
    const { calls } = makePool({
      'app.usp_request_decide': decided(),
      'app.usp_request_apply_approved': { recordset: [{ outcome: 'APPLIED', sync_status: 'PendingSAP', new_status: 'APPLIED', build_run_id: 7, message: null }] },
    });
    const r = await runDecideRequest(APPROVE, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, newStatus: 'APPLIED', needsApply: true });
    expect(r.apply).toEqual({ outcome: 'APPLIED', syncStatus: 'PendingSAP', newStatus: 'APPLIED', buildRunId: 7, message: null });
    expect(calls.map((c) => c.proc)).toEqual(['app.usp_identity_resolve', 'app.usp_request_decide', 'app.usp_request_apply_approved']);
    expect(calls[2]?.inputs).toEqual({ request_id: '5', actor: EMAIL, emit_result: 1 });
  });

  it('a STALE apply leaves the approval standing and reports it', async () => {
    makePool({
      'app.usp_request_decide': decided(),
      'app.usp_request_apply_approved': { recordset: [{ outcome: 'STALE', sync_status: 'Stale', new_status: 'STALE', build_run_id: 8, message: 'value moved' }] },
    });
    const r = await runDecideRequest(APPROVE, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, status: 'OK', newStatus: 'STALE', apply: { outcome: 'STALE', message: 'value moved' } });
  });

  it('an apply that cannot be called is reported as ERROR inside pply, the approval stands', async () => {
    makePool({
      'app.usp_request_decide': decided(),
      'app.usp_request_apply_approved': Object.assign(new Error('Could not find stored procedure'), { number: 2812 }),
    });
    const r = await runDecideRequest(APPROVE, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, status: 'OK', newStatus: 'APPROVED' });
    expect(r.apply).toMatchObject({ outcome: 'ERROR', syncStatus: null, newStatus: 'APPROVED', buildRunId: null });
    expect(r.apply?.message).toContain('could not be applied in gold (2812)');
    expect(JSON.stringify(r)).not.toContain('sql-token-value');
  });

  it('an empty apply answer is an ERROR, never a silent success', async () => {
    makePool({ 'app.usp_request_decide': decided(), 'app.usp_request_apply_approved': { recordset: [] } });
    const r = await runDecideRequest(APPROVE, TOKEN, getSqlToken);
    expect(r.apply?.outcome).toBe('ERROR');
    expect(r.newStatus).toBe('APPROVED');
  });
  it('a refused approval never reaches the apply', async () => {
    const { calls } = makePool({ 'app.usp_request_decide': refusal(50144, 'Approval is blocked by failed checks: OLD_VALUE_CURRENT.') });
    const r = await runDecideRequest({ requestId: 5, decision: 'APPROVE', comment: '', expectedStatus: '', returnTo: '' }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: false, status: 'REFUSED', errorCode: 50144 });
    expect(calls.some((c) => c.proc === 'app.usp_request_apply_approved')).toBe(false);
  });

  it('reject and return send their comment and never apply', async () => {
    const { calls } = makePool({ 'app.usp_request_decide': decided({ decision: 'RETURN', new_status: 'RETURNED', needs_apply: false }) });
    const r = await runDecideRequest({ requestId: 5, decision: 'RETURN', comment: 'wrong spelling', expectedStatus: '', returnTo: '' }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ newStatus: 'RETURNED', needsApply: false, apply: null });
    expect(calls[1]?.inputs).toMatchObject({ decision: 'RETURN', comment: 'wrong spelling', expected_status: null, return_recipient_type: null, return_recipient: null });
  });

  it('sends a picked return recipient as a USER; the procedure checks who it may be', async () => {
    const { calls } = makePool({ 'app.usp_request_decide': decided({ decision: 'RETURN', new_status: 'RETURNED', needs_apply: false }) });
    const r = await runDecideRequest({ requestId: 5, decision: 'RETURN', comment: 'check it', expectedStatus: '', returnTo: ' someone@example.test ' }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, newStatus: 'RETURNED' });
    expect(calls[1]?.inputs).toMatchObject({ return_recipient_type: 'USER', return_recipient: 'someone@example.test' });
  });

  it('refuses a return recipient on APPROVE or one that is not an e-mail, before any database call', async () => {
    const a = await runDecideRequest({ requestId: 5, decision: 'APPROVE', comment: '', expectedStatus: '', returnTo: 'someone@example.test' }, TOKEN, getSqlToken);
    const b = await runDecideRequest({ requestId: 5, decision: 'RETURN', comment: 'x', expectedStatus: '', returnTo: 'not an address' }, TOKEN, getSqlToken);
    expect(a).toMatchObject({ ok: false, status: 'INVALID' });
    expect(b).toMatchObject({ ok: false, status: 'INVALID' });
  });

  it('passes the server refusal for a recipient who may not receive it (50137)', async () => {
    makePool({ 'app.usp_request_decide': refusal(50137, 'A request can only be returned to its submitter, to a registered member of one of its two approval groups, or to yourself.') });
    const r = await runDecideRequest({ requestId: 5, decision: 'RETURN', comment: 'x', expectedStatus: '', returnTo: 'outsider@example.test' }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: false, status: 'REFUSED', errorCode: 50137 });
  });
});

describe('bulkApprove', () => {
  const bulk = {
    recordset: [
      { request_id: 5, request_ref: 'CR-000005', outcome: 'DECIDED', new_status: 'APPROVED', needs_apply: true, reason: null },
      { request_id: 6, request_ref: 'CR-000006', outcome: 'DECIDED', new_status: 'PENDING_ACCOUNTABLE', needs_apply: false, reason: null },
      { request_id: 7, request_ref: 'CR-000007', outcome: 'SKIPPED', new_status: null, needs_apply: false, reason: 'Approval is blocked by failed checks: OLD_VALUE_CURRENT.' },
      { request_id: 8, request_ref: 'CR-000008', outcome: 'DECIDED', new_status: 'APPROVED', needs_apply: true, reason: null },
    ],
  };

  it('sends the distinct ids to the one procedure, then applies only the final approvals in one batch call', async () => {
    const { calls } = makePool({
      'app.usp_request_bulk_decide': bulk,
      'app.usp_request_apply_approved_batch': {
        recordset: [
          { request_id: 5, outcome: 'APPLIED', sync_status: 'PendingSAP', new_status: 'APPLIED', build_run_id: 3, message: null },
          { request_id: 8, outcome: 'DEFERRED', sync_status: null, new_status: 'APPROVED', build_run_id: null, message: 'time budget spent' },
        ],
      },
    });
    const r = await runBulkApprove({ requestIds: '5, 6,7,5,8', comment: ' bulk ' }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, decided: 3, skipped: 1 });
    expect(r.results.map((x) => [x.requestId, x.outcome, x.newStatus, x.apply?.outcome ?? null])).toEqual([
      [5, 'DECIDED', 'APPLIED', 'APPLIED'],
      [6, 'DECIDED', 'PENDING_ACCOUNTABLE', null],
      [7, 'SKIPPED', null, null],
      [8, 'DECIDED', 'APPROVED', 'DEFERRED'],
    ]);
    expect(r.results[2]?.reason).toContain('OLD_VALUE_CURRENT');
    expect(calls[1]).toEqual({ proc: 'app.usp_request_bulk_decide', inputs: { request_ids: '5,6,7,8', actor_email: EMAIL, decision: 'APPROVE', comment: 'bulk' } });
    expect(calls.filter((c) => c.proc === 'app.usp_request_apply_approved_batch')).toEqual([
      { proc: 'app.usp_request_apply_approved_batch', inputs: { request_ids: '5,8', actor: EMAIL } },
    ]);
  });

  it('makes no apply call when nothing reached the final approval', async () => {
    const { calls } = makePool({ 'app.usp_request_bulk_decide': { recordset: [bulk.recordset[1]] } });
    const r = await runBulkApprove({ requestIds: '6', comment: '' }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, decided: 1, skipped: 0 });
    expect(calls.some((c) => c.proc === 'app.usp_request_apply_approved_batch')).toBe(false);
  });

  it('reports a failed batch call on every final approval, never as a failed bulk approval', async () => {
    makePool({ 'app.usp_request_bulk_decide': bulk, 'app.usp_request_apply_approved_batch': refusal(2812, 'Could not find stored procedure') });
    const r = await runBulkApprove({ requestIds: '5,6,7,8', comment: '' }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, status: 'OK', decided: 3 });
    expect(r.results.filter((x) => x.apply !== null).map((x) => [x.requestId, x.apply?.outcome, x.apply?.newStatus])).toEqual([
      [5, 'ERROR', 'APPROVED'],
      [8, 'ERROR', 'APPROVED'],
    ]);
    expect(r.results[0]?.apply?.message).toContain('could not be called (2812)');
  });
  it('returns a refusal of the whole call (for example an empty list) as REFUSED', async () => {
    makePool({ 'app.usp_request_bulk_decide': refusal(50152, 'At most 100 requests can be decided at once.') });
    const r = await runBulkApprove({ requestIds: '1', comment: '' }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: false, status: 'REFUSED', errorCode: 50152, decided: 0, skipped: 0, results: [] });
  });
});

describe('resubmitRequest and cancelRequest', () => {
  it('resubmits with the corrected value, as the person from the token', async () => {
    const { calls } = makePool({ 'app.usp_request_resubmit': { recordset: [{ request_id: 5, request_ref: 'CR-000005', new_status: 'PENDING_RESPONSIBLE', new_value: 'FIXED' }] } });
    const r = await runResubmitRequest({ requestId: 5, newValue: ' FIXED ', comment: '' }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, newStatus: 'PENDING_RESPONSIBLE', newValue: 'FIXED', requestRef: 'CR-000005' });
    expect(calls[1]).toEqual({
      proc: 'app.usp_request_resubmit',
      inputs: { request_id: '5', actor_email: EMAIL, new_value: 'FIXED', comment: null, reason: null, emit_result: 1 },
    });
  });

  it('passes a corrected reason, trimmed; blank keeps the request reason; more than 400 characters is refused', async () => {
    const { calls } = makePool({ 'app.usp_request_resubmit': { recordset: [{ request_id: 5, request_ref: 'CR-000005', new_status: 'PENDING_RESPONSIBLE', new_value: 'FIXED' }] } });
    await runResubmitRequest({ requestId: 5, newValue: '', comment: 'see photo', reason: '  nameplate shows maker B  ' }, TOKEN, getSqlToken);
    expect(calls[1]?.inputs).toMatchObject({ new_value: null, comment: 'see photo', reason: 'nameplate shows maker B' });
    await runResubmitRequest({ requestId: 5, newValue: '', comment: '', reason: '   ' }, TOKEN, getSqlToken);
    expect(calls.at(-1)?.inputs).toMatchObject({ reason: null });
    const tooLong = await runResubmitRequest({ requestId: 5, newValue: '', comment: '', reason: 'r'.repeat(401) }, TOKEN, getSqlToken);
    expect(tooLong.status).toBe('INVALID');
  });

  it('cancels as the person from the token and returns the old and new status', async () => {
    const { calls } = makePool({ 'app.usp_request_cancel': { recordset: [{ request_id: 5, request_ref: 'CR-000005', previous_status: 'RETURNED', new_status: 'CANCELLED' }] } });
    const r = await runCancelRequest({ requestId: 5, comment: 'no longer needed' }, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, previousStatus: 'RETURNED', newStatus: 'CANCELLED' });
    expect(calls[1]?.inputs).toEqual({ request_id: '5', actor_email: EMAIL, comment: 'no longer needed', emit_result: 1 });
  });
});

describe('getRequestChecks and getRequestEvidence', () => {
  it('returns the six checks in order, evaluated for the caller', async () => {
    const { calls } = makePool({
      'app.usp_request_checks': {
        recordset: [
          { request_status: 'PENDING_RESPONSIBLE', check_order: 1, check_code: 'ASSOCIATION_MATCH', check_status: 'PASS', message: 'ok', checked_at_utc: new Date('2026-11-16T10:00:00Z') },
          { request_status: 'PENDING_RESPONSIBLE', check_order: 2, check_code: 'OLD_VALUE_CURRENT', check_status: 'FAIL', message: 'moved', checked_at_utc: null },
        ],
      },
    });
    const r = await runRequestChecks(5, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, requestStatus: 'PENDING_RESPONSIBLE' });
    expect(r.checks).toEqual([
      { order: 1, code: 'ASSOCIATION_MATCH', checkStatus: 'PASS', message: 'ok', checkedAtUtc: '2026-11-16T10:00:00.000Z' },
      { order: 2, code: 'OLD_VALUE_CURRENT', checkStatus: 'FAIL', message: 'moved', checkedAtUtc: null },
    ]);
    expect(calls[1]).toEqual({ proc: 'app.usp_request_checks', inputs: { request_id: '5', actor_email: EMAIL } });
  });

  it('returns the evidence snapshot as JSON text', async () => {
    makePool({
      'app.usp_request_evidence': {
        recordset: [{ request_ref: 'CR-000005', created_at_utc: new Date('2026-11-16T09:00:00Z'), created_by: 'x@example.test', details_json: '{"event":"CREATED"}' }],
      },
    });
    const r = await runRequestEvidence(5, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: true, requestRef: 'CR-000005', createdAtUtc: '2026-11-16T09:00:00.000Z', detailsJson: '{"event":"CREATED"}' });
  });

  it('answers an unknown request with the procedure\'s refusal', async () => {
    makePool({ 'app.usp_request_evidence': refusal(50201, 'That request does not exist.') });
    const r = await runRequestEvidence(999, TOKEN, getSqlToken);
    expect(r).toMatchObject({ ok: false, status: 'REFUSED', errorCode: 50201, detailsJson: null });
  });
});
