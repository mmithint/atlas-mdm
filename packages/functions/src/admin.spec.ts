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
  columnKeysJson,
  nameList,
  roleFlags,
  runAdminPeople,
  runAdminReference,
  runMyAccessRequest,
  runRequestAccess,
  runSaveAdminPerson,
  runSaveRole,
  runSaveRoleSearchColumns,
} from './admin.js';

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

function makePool(answers: Record<string, unknown>, registered = true) {
  const calls: Call[] = [];
  const all: Record<string, unknown> = {
    'app.usp_identity_resolve': { recordset: registered ? [{ user_email: EMAIL }] : [] },
    ...answers,
  };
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
  it('name lists drop empty entries and enforce counts and lengths', () => {
    expect(nameList('x', ' a, ,b ', 5, 10)).toBe('a,b');
    expect(() => nameList('x', 'a,b,c', 2, 10)).toThrow();
    expect(() => nameList('x', 'abcdef', 5, 3)).toThrow();
  });

  it('role flags accept only the nine permission columns', () => {
    expect([...roleFlags('can_view, CAN_MANAGE_ADMIN')].sort()).toEqual(['can_manage_admin', 'can_view']);
    expect(roleFlags('').size).toBe(0);
    expect(() => roleFlags('can_fly')).toThrow();
  });

  it('search columns must be a JSON list of column names', () => {
    expect(columnKeysJson('["manufacturer","model_number"]')).toBe('["manufacturer","model_number"]');
    expect(columnKeysJson('[]')).toBe('[]');
    expect(() => columnKeysJson('{"a":1}')).toThrow();
    expect(() => columnKeysJson('["Bad Name"]')).toThrow();
    expect(() => columnKeysJson('not json')).toThrow();
  });
});

describe('reads', () => {
  it('getAdminPeople folds both result sets and splits the comma lists', async () => {
    const calls = makePool({
      'app.usp_admin_people': {
        recordsets: [
          [{ identity_id: 4, user_email: 'p@example.test', display_name: 'P', status: 'INVITED', is_linked: false, is_admin: 0, group_keys: 'G1,G2', direct_roles: '' }],
          [{ access_request_id: 9, external_id: ID, reported_email: 'p@example.test', status: 'PENDING', matched_identity_id: 4, matched_email: 'p@example.test' }],
        ],
      },
    });
    const answer = await runAdminPeople(TOKEN, getSqlToken);
    expect(answer.status).toBe('OK');
    expect(answer.people[0]).toMatchObject({ identityId: 4, status: 'INVITED', isLinked: false, groupKeys: ['G1', 'G2'], directRoles: [] });
    expect(answer.accessRequests[0]).toMatchObject({ accessRequestId: 9, userId: ID, matchedIdentityId: 4 });
    expect(business(calls)[0]?.inputs['actor_email']).toBe(EMAIL);
  });

  it('a procedure refusal comes back as REFUSED with its number', async () => {
    makePool({ 'app.usp_admin_people': refusal(50400, 'Only an admin can open Admin.') });
    const answer = await runAdminPeople(TOKEN, getSqlToken);
    expect(answer).toMatchObject({ ok: false, status: 'REFUSED', errorCode: 50400, people: [] });
  });

  it('getAdminReference refuses an unknown list before calling anything', async () => {
    const calls = makePool({});
    const answer = await runAdminReference({ area: 'nope', domain: '', className: '' }, TOKEN, getSqlToken);
    expect(answer.status).toBe('INVALID');
    expect(calls).toHaveLength(0);
  });

  it('getAdminReference reads the field map and its configured flag', async () => {
    makePool({ 'app.usp_admin_reference': { recordsets: [[{ template_name: 'T', is_active: true }], [{ is_configured: false }]] } });
    const answer = await runAdminReference({ area: 'field_map', domain: '', className: '' }, TOKEN, getSqlToken);
    expect(answer).toMatchObject({ status: 'OK', area: 'FIELD_MAP', rowCount: 1, isConfigured: false });
  });
});

describe('writes', () => {
  it('saveAdminPerson passes the caller, the mode and empty text as NULL', async () => {
    const calls = makePool({ 'app.usp_admin_person_save': { recordset: [{ identity_id: 5, user_email: 'n@example.test', is_active: true }] } });
    const answer = await runSaveAdminPerson({ mode: 'invite', email: 'N@Example.test', displayName: '', groupKeys: 'G1, G2' }, TOKEN, getSqlToken);
    expect(answer).toMatchObject({ status: 'OK', key: 'n@example.test', isActive: true });
    const call = business(calls)[0];
    expect(call?.inputs).toMatchObject({ actor_email: EMAIL, mode: 'INVITE', display_name: null, group_keys: 'G1,G2' });
  });

  it('saveRole sends every flag as a bit', async () => {
    const calls = makePool({ 'app.usp_admin_role_save': { recordset: [{ role_name: 'R', is_active: true }] } });
    await runSaveRole({ mode: 'UPDATE', roleName: 'R', description: '', flags: 'can_view,can_manage_admin' }, TOKEN, getSqlToken);
    const inputs = business(calls)[0]?.inputs ?? {};
    expect(inputs['can_view']).toBe(1);
    expect(inputs['can_manage_admin']).toBe(1);
    expect(inputs['can_submit_requests']).toBe(0);
  });

  it('the lock-out guard refusal reaches the screen', async () => {
    makePool({ 'app.usp_admin_search_columns_save': refusal(50461, 'There is no role with that name.') });
    const answer = await runSaveRoleSearchColumns({ roleName: 'X', columnKeysJson: '[]' }, TOKEN, getSqlToken);
    expect(answer).toMatchObject({ status: 'REFUSED', errorCode: 50461 });
  });

  it('an unregistered caller gets NOT_REGISTERED from an admin write', async () => {
    const calls = makePool({}, false);
    const answer = await runSaveAdminPerson({ mode: 'INVITE', email: 'n@example.test', displayName: '', groupKeys: '' }, TOKEN, getSqlToken);
    expect(answer.status).toBe('NOT_REGISTERED');
    expect(business(calls)).toHaveLength(0);
  });
});

describe('the not-registered functions', () => {
  it('requestAccess skips the identity step and passes the token user id, never one from the browser', async () => {
    const calls = makePool({ 'app.usp_access_request_create': { recordset: [{ access_request_id: 3, status: 'PENDING', is_new: true }] } }, false);
    const answer = await runRequestAccess({ reportedEmail: 'me@example.test', reportedName: 'Me' }, TOKEN, getSqlToken);
    expect(answer).toMatchObject({ status: 'OK', accessRequestId: 3, requestStatus: 'PENDING', isNew: true, userId: ID });
    expect(calls.map((c) => c.proc)).toEqual(['app.usp_access_request_create']);
    expect(calls[0]?.inputs['external_id']).toBe(ID);
  });

  it('requestAccess without a usable token is NOT_AUTHENTICATED and calls nothing', async () => {
    const calls = makePool({});
    const answer = await runRequestAccess({ reportedEmail: 'me@example.test', reportedName: '' }, null, getSqlToken);
    expect(answer.status).toBe('NOT_AUTHENTICATED');
    expect(calls).toHaveLength(0);
  });

  it('getMyAccessRequest returns nothing when the person never asked', async () => {
    makePool({ 'app.usp_access_request_mine': { recordset: [] } }, false);
    const answer = await runMyAccessRequest(TOKEN, getSqlToken);
    expect(answer).toMatchObject({ status: 'OK', accessRequestId: null, requestStatus: null });
  });
});
