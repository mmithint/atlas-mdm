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
  COLUMN_COUNTS,
  checkSearch,
  runEquipmentDetail,
  runEquipmentSearch,
  runFlocDetail,
  type SearchRequest,
} from './equipment.js';

const ID = '11111111-2222-3333-4444-555555555555';
function jwt(claims: Record<string, unknown>): string {
  const part = (v: unknown) => Buffer.from(JSON.stringify(v), 'utf8').toString('base64url');
  return `${part({ alg: 'none' })}.${part(claims)}.sig`;
}
const TOKEN = jwt({ sub: `/eid1/c/pub/t/T/a/A/workspaces/W/projects/P/users/${ID}` });
const getSqlToken = () => 'sql-token-value-that-must-never-be-logged';

interface Call {
  proc: string;
  inputs: Record<string, unknown>;
  outputs: string[];
}

/** A stand-in for a connection pool: records the procedure call, answers with `result`. */
function makePool(result: unknown, failWith?: Error) {
  const calls: Call[] = [];
  const close = vi.fn().mockResolvedValue(undefined);
  const pool = {
    request() {
      const inputs: Record<string, unknown> = {};
      const outputs: string[] = [];
      const req = {
        input(name: string, _type: unknown, value: unknown) {
          inputs[name] = value;
          return req;
        },
        output(name: string) {
          outputs.push(name);
          return req;
        },
        async execute(proc: string) {
          calls.push({ proc, inputs, outputs });
          if (failWith) throw failWith;
          return result;
        },
      };
      return req;
    },
    close,
  };
  openPool.mockResolvedValue(pool);
  return { calls, close };
}

const request = (over: Partial<SearchRequest> = {}): SearchRequest => ({
  mode: 'sorted',
  searchColumn: 'equipmentTagNumber',
  searchText: '  SYN-TAG  ',
  facility: '',
  sortColumn: 'equipmentNumber',
  sortDirection: 'desc',
  offset: 50,
  pageSize: 25,
  population: 'POV_HEATER',
  filtersJson: '',
  ...over,
});

const heaterRaw = {
  atlas_equipment_id: -4,
  equipment_number: 'SYN-EQ-0004',
  equipment_tag_number: 'SYN-TAG-0004',
  heat_duty: '1.5',
  is_deleted: null,
  rebuilt_at_utc: new Date('2000-01-01T00:00:00Z'),
  open_request_count: 2,
  invalid_rule_count: null,
  verification_pct: 60,
  seq: 99, // a column the contract does not know: must not reach the browser
};

beforeEach(() => {
  openPool.mockReset();
  vi.spyOn(console, 'log').mockImplementation(() => undefined);
  vi.spyOn(console, 'error').mockImplementation(() => undefined);
});

describe('the contract sizes (FINAL PLAN/01 section 6.1 and 09 section 9)', () => {
  it('carries the version-2 column counts', () => {
    expect(COLUMN_COUNTS).toEqual({ search: 36, installedAt: 8, classRow: 5, characteristic: 11, openChange: 10, ownership: 7, ruleStatus: 21, flocDetail: 14 });
  });
});

describe('checkSearch', () => {
  it('turns the screen words into the procedure words', () => {
    expect(checkSearch(request())).toEqual({
      mode: 'SORTED',
      searchColumn: 'equipment_tag_number',
      searchText: 'SYN-TAG',
      facility: '',
      sortColumn: 'equipment_number',
      sortDirection: 'DESC',
      offset: 50,
      pageSize: 25,
      population: 'POV_HEATER',
      filtersJson: null,
    });
  });

  it('turns the filter boxes into snake_case JSON and checks the population', () => {
    const c = checkSearch(request({ population: 'all', filtersJson: JSON.stringify([{ column: 'manufacturer', text: ' SYN ' }]) }));
    expect(c.population).toBe('ALL');
    expect(c.filtersJson).toBe('[{"column":"manufacturer","text":"SYN"}]');
  });

  it.each<[string, Partial<SearchRequest>]>([
    ['an unknown mode', { mode: 'FIND' }],
    ['a search column that is not an identifier', { searchColumn: 'equipmentId; DROP TABLE x' }],
    ['a search column that starts with a capital', { searchColumn: 'EquipmentTag' }],
    ['an empty sort column', { sortColumn: '' }],
    ['a sort column with SQL in it', { sortColumn: 'equipmentId--' }],
    ['a sort direction that is neither asc nor desc', { sortDirection: 'sideways' }],
    ['a negative offset', { offset: -1 }],
    ['a fractional offset', { offset: 1.5 }],
    ['a page size of 0', { pageSize: 0 }],
    ['a page size above 100', { pageSize: 101 }],
    ['a search text over 100 characters', { searchText: 'x'.repeat(101) }],
    ['a facility over 40 characters', { facility: 'x'.repeat(41) }],
    ['a search text that is not text', { searchText: 42 as unknown as string }],
    ['a page size that is not a number', { pageSize: '50' as unknown as number }],
    ['an unknown population', { population: 'SOME' }],
    ['filters that are not JSON', { filtersJson: '{oops' }],
    ['filters that are not a list', { filtersJson: '{}' }],
    ['a filter column with SQL in it', { filtersJson: '[{"column":"x; DROP","text":"a"}]' }],
    ['more than 20 filters', { filtersJson: JSON.stringify(Array.from({ length: 21 }, () => ({ column: 'manufacturer', text: 'a' }))) }],
  ])('refuses %s', (_label, over) => {
    expect(() => checkSearch(request(over))).toThrow(/Invalid search/);
  });

  it('accepts the biggest page and the first page', () => {
    expect(() => checkSearch(request({ pageSize: 100, offset: 0 }))).not.toThrow();
  });
});

describe('runEquipmentSearch', () => {
  it('refuses a caller who is not signed in, before touching the database', async () => {
    for (const token of [undefined, 'not-a-token']) {
      const r = await runEquipmentSearch(request(), token, getSqlToken);
      expect(r.error).toMatch(/not signed in/);
      expect(r.rows).toEqual([]);
    }
    expect(openPool).not.toHaveBeenCalled();
  });

  it('refuses bad input before touching the database', async () => {
    const r = await runEquipmentSearch(request({ pageSize: 500 }), TOKEN, getSqlToken);
    expect(r.error).toMatch(/Invalid search/);
    expect(openPool).not.toHaveBeenCalled();
  });

  it('answers a good read with error null', async () => {
    makePool({ recordset: [], output: {} });
    expect((await runEquipmentSearch(request(), TOKEN, getSqlToken)).error).toBeNull();
  });

  it('runs the one procedure with the cleaned values and asks for the three summary outputs', async () => {
    const { calls } = makePool({ recordset: [], output: { total_matches: 0, has_more: false, truncated: false } });
    await runEquipmentSearch(request({ facility: ' SYN-FL-AREA-01 ' }), TOKEN, getSqlToken);
    expect(calls).toHaveLength(1);
    expect(calls[0]).toEqual({
      proc: 'app.usp_equipment_search',
      inputs: {
        mode: 'SORTED',
        search_column: 'equipment_tag_number',
        search_text: 'SYN-TAG',
        facility: 'SYN-FL-AREA-01',
        sort_column: 'equipment_number',
        sort_direction: 'DESC',
        offset: 50,
        page_size: 25,
        filters_json: null,
        population: 'POV_HEATER',
      },
      outputs: ['total_matches', 'has_more', 'truncated'],
    });
  });

  it('returns typed rows: camelCase, blanks as null, dates as ISO text, unknown columns dropped', async () => {
    makePool({
      recordset: [heaterRaw],
      output: { total_matches: 41, has_more: true, truncated: false },
    });
    const r = await runEquipmentSearch(request(), TOKEN, getSqlToken);
    expect(r.rows).toHaveLength(1);
    const row = r.rows[0]!;
    expect(row.atlasEquipmentId).toBe(-4);
    expect(row.equipmentTagNumber).toBe('SYN-TAG-0004');
    expect(row.heatDuty).toBe('1.5');
    expect(row.isDeleted).toBeNull();
    expect(row.rebuiltAtUtc).toBe('2000-01-01T00:00:00.000Z');
    expect(row.manufacturer).toBeNull(); // not in the database row: a blank, never undefined
    expect(row.openRequestCount).toBe(2);
    expect(row.invalidRuleCount).toBeNull();
    expect('seq' in row).toBe(false);
    expect(Object.keys(row)).toHaveLength(COLUMN_COUNTS.search);
    expect(r).toMatchObject({ totalMatches: 41, hasMore: true, truncated: false });
  });

  it('reads the summary flags whether the driver gives booleans or 0/1', async () => {
    makePool({ recordset: [], output: { total_matches: 7, has_more: 0, truncated: 1 } });
    const r = await runEquipmentSearch(request({ mode: 'MATCH' }), TOKEN, getSqlToken);
    expect(r).toMatchObject({ totalMatches: 7, hasMore: false, truncated: true });
  });

  it('reports how long it took inside the function', async () => {
    makePool({ recordset: [], output: {} });
    const r = await runEquipmentSearch(request(), TOKEN, getSqlToken);
    for (const ms of [r.timing.connectMs, r.timing.queryMs, r.timing.totalMs]) {
      expect(Number.isInteger(ms)).toBe(true);
      expect(ms).toBeGreaterThanOrEqual(0);
    }
    expect(r.timing.totalMs).toBeGreaterThanOrEqual(r.timing.queryMs);
  });

  it('closes the connection, and returns what the database said as `error` (never thrown), without the token', async () => {
    const { close } = makePool(null, Object.assign(new Error('that column cannot be searched.'), { number: 50014 }));
    const r = await runEquipmentSearch(request(), TOKEN, getSqlToken);
    expect(r.error).toContain('Could not read the equipment (50014): that column cannot be searched.');
    expect(r.error).not.toContain('sql-token-value');
    expect(r).toMatchObject({ rows: [], totalMatches: 0, hasMore: false, truncated: false });
    expect(r.timing.totalMs).toBeGreaterThanOrEqual(0);
    expect(close).toHaveBeenCalledTimes(1);
  });

  it('returns a failure to open the connection as `error` too', async () => {
    openPool.mockRejectedValue(new Error('Login failed for user'));
    const r = await runEquipmentSearch(request(), TOKEN, getSqlToken);
    expect(r.error).toContain('Login failed for user');
  });

  it('closes the connection after a good read too', async () => {
    const { close } = makePool({ recordset: [], output: {} });
    await runEquipmentSearch(request(), TOKEN, getSqlToken);
    expect(close).toHaveBeenCalledTimes(1);
  });
});

describe('runEquipmentDetail', () => {
  const flocRaw = { atlas_floc_id: -1004, functional_location: 'SYN-FL-0004', primary_floc_class: 'SYN_FLOC' };
  const classRaw = { class_seq: 1, class_name: 'SYN_HEATER', class_description: null, is_primary: true, sap_sync_status: 'InSync' };
  const charRaw = { class_name: 'SYN_HEATER', characteristic: 'SYN_CHAR', data_type: 'CHAR', current_value: 'A', has_value_list: false, has_definition: true };
  const changeRaw = { request_id: BigInt(12), request_ref: 'CR-000012', request_status: 'APPLIED', status_group: 'SAP_FLOW', target_label: 'Manufacturer', target_key: 'F:MANUFACTURER', sap_status: 'PendingSAP', requested_at_utc: new Date('2026-11-14T10:00:00Z') };
  const ownerRaw = { field_ownership_key: 'EQUIPMENT|HEAT_DUTY', entity_type: 'EQUIPMENT', field_code: 'HEAT_DUTY', label: 'Heat duty', responsible_role: 'Operations-IOC', accountable_role: 'SAPBusinessSupport', route_id: 3 };
  const ruleRaw = {
    rule_id: 'SYN_RULE', rule_version: 1, rule_name: 'SYN rule', severity: 'WARN', request_mode: 'REPORT_ONLY', rule_status: 'INVALID',
    run_id: '-1', checked_at_utc: new Date('2026-11-22T02:11:00Z'), result_count: 1, result_id: '-7', violation_description: 'SYN found',
    note: null, current_value: 'A', proposed_value: 'B', fix_target_code: 'F:MANUFACTURER', fix_target_label: 'Manufacturer', fix_value: 'B',
    request_id: null, request_ref: null, request_status: null, request_outcome: null,
  };
  const six = () => ({ recordsets: [[heaterRaw], [flocRaw], [classRaw], [charRaw], [changeRaw], [ownerRaw], [ruleRaw]] });

  it('refuses a caller who is not signed in, and a bad id, before touching the database', async () => {
    expect((await runEquipmentDetail(-4, undefined, getSqlToken)).error).toMatch(/not signed in/);
    for (const bad of [1.5, Number.NaN, 2_147_483_648, -2_147_483_649, '4' as unknown as number]) {
      const r = await runEquipmentDetail(bad, TOKEN, getSqlToken);
      expect(r.error).toMatch(/Invalid request/);
      expect(r.found).toBe(false);
    }
    expect(openPool).not.toHaveBeenCalled();
  });

  it('says what it received when it refuses an id, without printing an object\'s contents', async () => {
    const said = async (value: unknown) => (await runEquipmentDetail(value as number, TOKEN, getSqlToken)).error;
    expect(await said('4')).toContain('received string 4');
    expect(await said(null)).toContain('received null');
    const object = await said({ accessToken: 'secret-value', Tokens: {} });
    expect(object).toContain('an object with the keys accessToken, Tokens');
    expect(object).not.toContain('secret-value');
  });

  it('accepts negative (synthetic), zero and the largest int ids: existence is the procedure\'s answer', async () => {
    for (const id of [-2_147_483_648, -4, 0, 2_147_483_647]) {
      const { calls } = makePool({ recordsets: [[], [], [], [], [], []] });
      const r = await runEquipmentDetail(id, TOKEN, getSqlToken);
      expect(r.error).toBeNull();
      expect(calls[0]).toEqual({ proc: 'app.usp_equipment_detail', inputs: { atlas_equipment_id: id }, outputs: [] });
    }
  });

  it('maps the seven result sets', async () => {
    makePool(six());
    const r = await runEquipmentDetail(-4, TOKEN, getSqlToken);
    expect(r.error).toBeNull();
    expect(r.found).toBe(true);
    expect(r.equipment?.equipmentNumber).toBe('SYN-EQ-0004');
    expect(Object.keys(r.equipment ?? {})).toHaveLength(COLUMN_COUNTS.search);
    expect(r.floc).toMatchObject({ atlasFlocId: -1004, functionalLocation: 'SYN-FL-0004', flocDescription: null });
    expect(Object.keys(r.floc ?? {})).toHaveLength(COLUMN_COUNTS.installedAt);
    expect(r.classes[0]).toEqual({ classSeq: 1, className: 'SYN_HEATER', classDescription: null, isPrimary: true, sapSyncStatus: 'InSync' });
    expect(r.characteristics[0]).toMatchObject({ characteristic: 'SYN_CHAR', currentValue: 'A', unit: null });
    expect(Object.keys(r.characteristics[0] ?? {})).toHaveLength(COLUMN_COUNTS.characteristic);
    expect(r.openChanges[0]).toMatchObject({ requestId: '12', sapStatus: 'PendingSAP', requestedAtUtc: '2026-11-14T10:00:00.000Z' });
    expect(r.ownership[0]).toMatchObject({ fieldCode: 'HEAT_DUTY', routeId: 3 });
    expect(r.ruleStatus[0]).toMatchObject({ ruleId: 'SYN_RULE', ruleStatus: 'INVALID', runId: '-1', fixTargetCode: 'F:MANUFACTURER', fixValue: 'B', requestId: null, checkedAtUtc: '2026-11-22T02:11:00.000Z' });
    expect(Object.keys(r.ruleStatus[0] ?? {})).toHaveLength(COLUMN_COUNTS.ruleStatus);
  });

  it('gives no badges when the procedure sends no seventh set (before app5_1 ran)', async () => {
    makePool({ recordsets: [[heaterRaw], [], [], [], [], []] });
    const r = await runEquipmentDetail(-4, TOKEN, getSqlToken);
    expect(r.error).toBeNull();
    expect(r.ruleStatus).toEqual([]);
  });

  it('says "not found" for an id with no equipment, and still carries the owners', async () => {
    makePool({ recordsets: [[], [], [], [], [], [ownerRaw]] });
    const r = await runEquipmentDetail(-999999, TOKEN, getSqlToken);
    expect(r).toMatchObject({ found: false, equipment: null, floc: null, classes: [], characteristics: [] });
    expect(r.ownership).toHaveLength(1);
  });

  it('closes the connection when the database fails, and returns the failure as error, without the token', async () => {
    const { close } = makePool(null, new Error('boom'));
    const r = await runEquipmentDetail(-4, TOKEN, getSqlToken);
    expect(r.error).toMatch(/Could not read the equipment.*boom/);
    expect(r.error).not.toContain('sql-token-value');
    expect(r).toMatchObject({ found: false, equipment: null, floc: null, classes: [], characteristics: [], openChanges: [], ownership: [], ruleStatus: [] });
    expect(close).toHaveBeenCalledTimes(1);
  });

  it('returns a mistake while shaping the answer as error too, so it is never lost', async () => {
    makePool({ recordsets: [[heaterRaw], [], [null], [], [], []] });
    expect((await runEquipmentDetail(-4, TOKEN, getSqlToken)).error).not.toBeNull();
  });
});

describe('runFlocDetail', () => {
  const flocRaw = { atlas_floc_id: -1004, functional_location: 'SYN-FL-0004', parent_atlas_floc_id: -1000, hierarchy_depth: 3, latitude: null };
  const equipRaw = { atlas_equipment_id: -4, equipment_number: 'SYN-EQ-0004', in_heater_population: true, open_request_count: 1, extra: 1 };
  const childRaw = { atlas_floc_id: -1005, functional_location: 'SYN-FL-0005', flocDescription: null };

  it('refuses a caller who is not signed in, and a bad id, before touching the database', async () => {
    expect((await runFlocDetail(-1004, undefined, getSqlToken)).error).toMatch(/not signed in/);
    expect((await runFlocDetail(1.5, TOKEN, getSqlToken)).error).toMatch(/Invalid request/);
    expect(openPool).not.toHaveBeenCalled();
  });

  it('runs the one procedure and maps the six result sets', async () => {
    const { calls } = makePool({ recordsets: [[flocRaw], [], [], [equipRaw], [childRaw], []] });
    const r = await runFlocDetail(-1004, TOKEN, getSqlToken);
    expect(calls).toEqual([{ proc: 'app.usp_floc_detail', inputs: { atlas_floc_id: -1004 }, outputs: [] }]);
    expect(r.error).toBeNull();
    expect(r.found).toBe(true);
    expect(r.floc).toMatchObject({ atlasFlocId: -1004, parentAtlasFlocId: -1000, hierarchyDepth: 3, latitude: null });
    expect(Object.keys(r.floc ?? {})).toHaveLength(COLUMN_COUNTS.flocDetail);
    expect(r.equipment[0]).toEqual({ atlasEquipmentId: -4, equipmentNumber: 'SYN-EQ-0004', equipmentDescription: null, equipmentTagNumber: null, primaryEquipClass: null, inHeaterPopulation: true, openRequestCount: 1 });
    expect(r.children[0]?.functionalLocation).toBe('SYN-FL-0005');
  });

  it('says "not found" for an unknown FLOC and returns a failure as error', async () => {
    makePool({ recordsets: [[], [], [], [], [], []] });
    expect((await runFlocDetail(-9, TOKEN, getSqlToken)).found).toBe(false);
    const { close } = makePool(null, new Error('boom'));
    const r = await runFlocDetail(-9, TOKEN, getSqlToken);
    expect(r.error).toContain('boom');
    expect(close).toHaveBeenCalledTimes(1);
  });
});