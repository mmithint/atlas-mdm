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

import { runNewField, runNewFieldForm, runNewFieldMatches, runSubmitNewField, type SubmitNewFieldInput } from './new-field.js';

const ID = '11111111-2222-3333-4444-555555555555';
function jwt(claims: Record<string, unknown>): string {
  const part = (v: unknown) => Buffer.from(JSON.stringify(v), 'utf8').toString('base64url');
  return `${part({ alg: 'none' })}.${part(claims)}.sig`;
}
const TOKEN = jwt({ sub: `/eid1/c/pub/t/T/a/A/workspaces/W/projects/P/users/${ID}` });
const getSqlToken = () => 'sql-token';
const EMAIL = 'new.field@example.test';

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

const SUBMIT: SubmitNewFieldInput = {
  objectType: 'EQUIPMENT',
  proposedName: 'syn_heat_source',
  description: 'Synthetic field',
  dataType: 'CHAR',
  inputType: 'DROPDOWN',
  unit: '',
  requirement: 'CONDITIONAL',
  justification: 'Synthetic reason',
  notes: '',
  sampleData: '',
  classesJson: '["SYN_CLASS"]',
  valuesJson: '["SYN_A","SYN_B"]',
  requestId: 0,
};

beforeEach(() => {
  openPool.mockReset();
  vi.spyOn(console, 'log').mockImplementation(() => undefined);
  vi.spyOn(console, 'error').mockImplementation(() => undefined);
});

describe('input checks (nothing is sent)', () => {
  it('the form needs EQUIPMENT or FLOC', async () => {
    expect((await runNewFieldForm('PUMP', TOKEN, getSqlToken)).status).toBe('INVALID');
    expect(openPool).not.toHaveBeenCalled();
  });

  it('submit refuses a bad name, a 31-character name, an unknown data type, a class of 19, a value of 71, no justification', async () => {
    expect((await runSubmitNewField({ ...SUBMIT, proposedName: 'SYN-1' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runSubmitNewField({ ...SUBMIT, proposedName: 'S'.repeat(31) }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runSubmitNewField({ ...SUBMIT, dataType: 'TEXT' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runSubmitNewField({ ...SUBMIT, classesJson: JSON.stringify(['C'.repeat(19)]) }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runSubmitNewField({ ...SUBMIT, valuesJson: JSON.stringify(['V'.repeat(71)]) }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runSubmitNewField({ ...SUBMIT, classesJson: '{"a":1}' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runSubmitNewField({ ...SUBMIT, justification: '  ' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect(openPool).not.toHaveBeenCalled();
  });

  it('answers NOT_AUTHENTICATED without a token', async () => {
    expect((await runNewField(5, null, getSqlToken)).status).toBe('NOT_AUTHENTICATED');
    expect(openPool).not.toHaveBeenCalled();
  });
});

describe('reads', () => {
  it('form passes the object type and reads the classes', async () => {
    const calls = makePool({ 'app.usp_characteristic_request_form': { recordset: [{ class_code: 'SYN_CLASS', class_description: 'Synthetic' }] } });
    const r = await runNewFieldForm('FLOC', TOKEN, getSqlToken);
    expect(business(calls)[0]).toMatchObject({ proc: 'app.usp_characteristic_request_form', inputs: { object_type: 'FLOC' } });
    expect(r.classes).toEqual([{ classCode: 'SYN_CLASS', classDescription: 'Synthetic' }]);
  });

  it('matches: 0 becomes NULL; blocking and close rows are read', async () => {
    const calls = makePool({
      'app.usp_characteristic_request_matches': {
        recordset: [
          { source: 'REQUEST', match_kind: 'EXACT', is_blocking: 1, name: 'SYN_X', request_id: 9, request_ref: 'CR-9', request_status: 'APPROVED' },
          { source: 'SAP', match_kind: 'CLOSE', is_blocking: 0, name: 'HB_SYN_X', class_name: 'SYN_CLASS', class_count: 2 },
        ],
      },
    });
    const r = await runNewFieldMatches({ name: 'syn_x', excludeRequestId: 0 }, TOKEN, getSqlToken);
    expect(business(calls)[0].inputs).toMatchObject({ name: 'syn_x', exclude_request_id: null });
    expect(r.matches[0]).toMatchObject({ source: 'REQUEST', isBlocking: true, requestRef: 'CR-9' });
    expect(r.matches[1]).toMatchObject({ source: 'SAP', matchKind: 'CLOSE', isBlocking: false, classCount: 2 });
  });

  it('read passes the caller and reads the three result sets', async () => {
    const calls = makePool({
      'app.usp_characteristic_request_read': {
        recordsets: [
          [{ request_id: 5, request_ref: 'CR-5', request_status: 'RETURNED', object_type: 'EQUIPMENT', proposed_name: 'SYN_X', description: 'd',
             data_type: 'CHAR', input_type: 'DROPDOWN', requirement: 'OPTIONAL', justification: 'j', can_resend: 1, is_sent_to_governance: 0 }],
          [{ class_code: 'SYN_CLASS', class_description: null, in_list: 0 }],
          [{ seq: 1, allowed_value: 'SYN_A' }],
        ],
      },
    });
    const r = await runNewField(5, TOKEN, getSqlToken);
    expect(business(calls)[0].inputs).toMatchObject({ request_id: 5, actor_email: EMAIL });
    expect(r.header).toMatchObject({ requestRef: 'CR-5', canResend: true, isSentToGovernance: false, inputType: 'DROPDOWN' });
    expect(r.classes).toEqual([{ classCode: 'SYN_CLASS', classDescription: null, inList: false }]);
    expect(r.values).toEqual(['SYN_A']);
  });

  it('read of another kind of request: no header, nothing else', async () => {
    makePool({ 'app.usp_characteristic_request_read': { recordsets: [] } });
    const r = await runNewField(5, TOKEN, getSqlToken);
    expect(r.header).toBeNull();
    expect(r.values).toEqual([]);
  });
});

describe('submit', () => {
  it('sends the name in upper case, the caller from the token, blanks as NULL, 0 as a new request', async () => {
    const calls = makePool({ 'app.usp_characteristic_request_submit': { recordset: [{ request_id: 12, request_ref: 'CR-12', outcome: 'CREATED' }] } });
    const r = await runSubmitNewField(SUBMIT, TOKEN, getSqlToken);
    expect(business(calls)[0].inputs).toMatchObject({
      submitted_by: EMAIL,
      object_type: 'EQUIPMENT',
      proposed_name: 'SYN_HEAT_SOURCE',
      unit: null,
      notes: null,
      request_id: null,
      classes_json: '["SYN_CLASS"]',
    });
    expect(r).toMatchObject({ ok: true, requestId: 12, requestRef: 'CR-12', outcome: 'CREATED' });
  });

  it('a resend passes the request; free entry passes no values', async () => {
    const calls = makePool({ 'app.usp_characteristic_request_submit': { recordset: [{ request_id: 5, request_ref: 'CR-5', outcome: 'RESUBMITTED' }] } });
    await runSubmitNewField({ ...SUBMIT, inputType: 'FREE', valuesJson: '', requestId: 5 }, TOKEN, getSqlToken);
    expect(business(calls)[0].inputs).toMatchObject({ request_id: 5, values_json: null, input_type: 'FREE' });
  });

  it('hands back the procedure refusal with its number', async () => {
    makePool({ 'app.usp_characteristic_request_submit': refusal(50878, 'SYN_X is already requested in CR-9 (status: APPROVED). Open that request instead.') });
    const r = await runSubmitNewField(SUBMIT, TOKEN, getSqlToken);
    expect(r.ok).toBe(false);
    expect(r.errorCode).toBe(50878);
    expect(r.error).toContain('CR-9');
  });
});
