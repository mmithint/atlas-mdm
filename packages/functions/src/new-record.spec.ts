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
  runCompleteNewRecord,
  runNewRecord,
  runNewRecordCandidates,
  runNewRecordForm,
  runSearchParentFloc,
  runSubmitNewRecord,
  type SubmitNewRecordInput,
} from './new-record.js';

const ID = '11111111-2222-3333-4444-555555555555';
const FORM = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
function jwt(claims: Record<string, unknown>): string {
  const part = (v: unknown) => Buffer.from(JSON.stringify(v), 'utf8').toString('base64url');
  return `${part({ alg: 'none' })}.${part(claims)}.sig`;
}
const TOKEN = jwt({ sub: `/eid1/c/pub/t/T/a/A/workspaces/W/projects/P/users/${ID}` });
const getSqlToken = () => 'sql-token';
const EMAIL = 'new.heater@example.test';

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

const VALUES = JSON.stringify([
  { field_code: 'EQUIP_CLASS', value: 'SYN_CLASS' },
  { field_code: 'EQUIPMENT_DESCRIPTION', value: 'SYN heater' },
  { field_code: 'EQUIPMENT_TAG_NUMBER', value: 'SYN-1' },
]);

const SUBMIT: SubmitNewRecordInput = {
  submissionId: FORM,
  parentAtlasFlocId: 7,
  valuesJson: VALUES,
  reason: '',
  comment: '',
  searchMode: '',
  businessUnit: '',
  subAsset: '',
  facility: '',
  well: '',
  latitude: '',
  longitude: '',
  deviceEntryUtc: '',
  requestId: 0,
};

beforeEach(() => {
  openPool.mockReset();
  vi.spyOn(console, 'log').mockImplementation(() => undefined);
  vi.spyOn(console, 'error').mockImplementation(() => undefined);
});

describe('input checks (nothing is sent)', () => {
  it('parent search needs 2 characters', async () => {
    expect((await runSearchParentFloc('x', TOKEN, getSqlToken)).status).toBe('INVALID');
    expect(openPool).not.toHaveBeenCalled();
  });

  it('submit refuses a bad form id, values that are not a list of pairs, an unknown mode, no parent', async () => {
    expect((await runSubmitNewRecord({ ...SUBMIT, submissionId: 'nope' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runSubmitNewRecord({ ...SUBMIT, valuesJson: '{"a":1}' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runSubmitNewRecord({ ...SUBMIT, valuesJson: '[{"value":"x"}]' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runSubmitNewRecord({ ...SUBMIT, searchMode: 'BY_AIR' }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect((await runSubmitNewRecord({ ...SUBMIT, parentAtlasFlocId: 0 }, TOKEN, getSqlToken)).status).toBe('INVALID');
    expect(openPool).not.toHaveBeenCalled();
  });

  it('complete needs a pending status shown', async () => {
    const r = await runCompleteNewRecord({ requestId: 5, valuesJson: '[]', expectedStatus: 'APPROVED', comment: '' }, TOKEN, getSqlToken);
    expect(r.status).toBe('INVALID');
  });

  it('answers NOT_AUTHENTICATED without a token', async () => {
    expect((await runNewRecord(5, null, getSqlToken)).status).toBe('NOT_AUTHENTICATED');
    expect(openPool).not.toHaveBeenCalled();
  });
});

describe('reads', () => {
  it('parent search passes the text and reads the FLOCs', async () => {
    const calls = makePool({ 'app.usp_new_record_parent_search': { recordset: [{ atlas_floc_id: 7, functional_location: 'SYN-F', equipment_count: 2 }] } });
    const r = await runSearchParentFloc('  syn ', TOKEN, getSqlToken);
    expect(business(calls)[0].inputs).toMatchObject({ q: 'syn', top: 25 });
    expect(r.flocs[0]).toMatchObject({ atlasFlocId: 7, functionalLocation: 'SYN-F', equipmentCount: 2 });
  });

  it('form: 0 and blank become NULL; the three result sets are read', async () => {
    const calls = makePool({
      'app.usp_new_record_form': {
        recordsets: [
          [],
          [{ field_code: 'H:equipment.category_code', section: 'SAP', label: 'Category', list_kind: 'DOMAIN', is_required_final: 1, prefill_source: 'CLASS', prefill_value: null }],
          [{ list_kind: 'CLASS', parent_code: '', code: 'SYN_CLASS', label: 'Synthetic class' }],
        ],
      },
    });
    const r = await runNewRecordForm({ parentAtlasFlocId: 0, equipClass: '' }, TOKEN, getSqlToken);
    expect(business(calls)[0].inputs).toMatchObject({ parent_atlas_floc_id: null, equip_class: null });
    expect(r.parent).toBeNull();
    expect(r.fields[0]).toMatchObject({ fieldCode: 'H:equipment.category_code', section: 'SAP', isRequiredFinal: true, prefillSource: 'CLASS' });
    expect(r.lists[0]).toMatchObject({ listKind: 'CLASS', code: 'SYN_CLASS' });
  });

  it('candidates: blanks become NULL; blocking rows are read', async () => {
    const calls = makePool({
      'app.usp_new_record_candidates': { recordset: [{ source: 'REQUEST', match_on: 'TECH_ID', is_blocking: 1, request_id: 3, request_ref: 'CR-000003' }] },
    });
    const r = await runNewRecordCandidates({ parentAtlasFlocId: 7, pidTag: '', techId: 'SYN-1', serial: '', includeAtFloc: 1, excludeRequestId: 0 }, TOKEN, getSqlToken);
    expect(business(calls)[0].inputs).toMatchObject({ parent_atlas_floc_id: 7, pid_tag: null, tech_id: 'SYN-1', serial: null, include_at_floc: 1, exclude_request_id: null });
    expect(r.candidates[0]).toMatchObject({ source: 'REQUEST', isBlocking: true, requestRef: 'CR-000003' });
  });

  it('getNewRecord passes the caller and reads header and values', async () => {
    const calls = makePool({
      'app.usp_new_record_read': {
        recordsets: [
          [{ request_id: 5, request_ref: 'CR-000005', request_status: 'PENDING_ACCOUNTABLE', missing_count: 2, can_complete: 1, required_source: 'FALLBACK' }],
          [{ field_code: 'H:equipment.startup_date', section: 'SAP', label: 'Start-up date', data_type: 'DATE', is_required_final: 1, is_missing: 1 }],
        ],
      },
    });
    const r = await runNewRecord(5, TOKEN, getSqlToken);
    expect(business(calls)[0].inputs).toMatchObject({ request_id: 5, actor_email: EMAIL });
    expect(r.header).toMatchObject({ requestRef: 'CR-000005', missingCount: 2, canComplete: true, requiredSource: 'FALLBACK' });
    expect(r.values[0]).toMatchObject({ fieldCode: 'H:equipment.startup_date', isMissing: true });
  });
});

describe('writes', () => {
  it('submit: the caller from the token, blanks as NULL, form version, the answer row', async () => {
    const calls = makePool({
      'app.usp_new_record_submit': { recordset: [{ request_id: 9, request_ref: 'CR-000009', outcome: 'CREATED', responsible_group: 'G1', accountable_group: 'G2' }] },
    });
    const r = await runSubmitNewRecord(SUBMIT, TOKEN, getSqlToken);
    expect(r.ok).toBe(true);
    expect(business(calls)[0].inputs).toMatchObject({
      submitted_by: EMAIL,
      parent_atlas_floc_id: 7,
      submission_id: FORM,
      search_mode: null,
      reason: null,
      request_id: null,
      form_version: 'NH-1',
    });
    expect(r).toMatchObject({ requestId: 9, requestRef: 'CR-000009', outcome: 'CREATED' });
  });

  it('submit: a duplicate refused by the procedure comes back REFUSED with its number', async () => {
    makePool({ 'app.usp_new_record_submit': refusal(50815, 'already requested in CR-000003') });
    const r = await runSubmitNewRecord({ ...SUBMIT, searchMode: 'manual_facility' }, TOKEN, getSqlToken);
    expect(r.status).toBe('REFUSED');
    expect(r.errorCode).toBe(50815);
    expect(r.requestId).toBeNull();
  });

  it('complete: passes the status shown and reads the counts', async () => {
    const calls = makePool({ 'app.usp_new_record_complete': { recordset: [{ request_id: 5, changed_count: 1, missing_count: 0 }] } });
    const r = await runCompleteNewRecord(
      { requestId: 5, valuesJson: '[{"field_code":"H:equipment.startup_date","value":"2026-01-15"}]', expectedStatus: 'pending_accountable', comment: '' },
      TOKEN,
      getSqlToken
    );
    expect(business(calls)[0].inputs).toMatchObject({ actor_email: EMAIL, request_id: 5, expected_status: 'PENDING_ACCOUNTABLE', comment: null });
    expect(r).toMatchObject({ changedCount: 1, missingCount: 0 });
  });
});
