/**
 * `searchEquipment`, `getEquipmentDetail`, `getFlocDetail`: the reads behind screens S-4 and S-5 (read path C, D-17;
 * MIG-3 on the version-2 contract: ATLAS ids, the heater / all-ORCM switch D-34, CR-1's column filters D-35).
 *
 *   searchEquipment     -> app.usp_equipment_search   (the search rules live there)
 *   getEquipmentDetail  -> app.usp_equipment_detail   (seven result sets, one connection; set 7 = rule badges, APP-5)
 *   getFlocDetail       -> app.usp_floc_detail        (six result sets, one connection)
 *
 * Each one checks the caller, checks the input, runs ONE procedure and returns typed rows. Nothing is written. Names
 * only in the log: a row can be client data. Every answer carries `timing` (connect, query, total, in milliseconds).
 */
import sql from 'mssql';
import type { ConnectionPool } from 'mssql';

import { callerId } from './identity.js';
import { describeSqlError, openPool } from './sql.js';

// ---------------------------------------------------------------------------
// What the screens receive (camelCase names of the procedures' columns)
// ---------------------------------------------------------------------------

/** The columns of app.vw_equipment_search (09 section 9.2). Bigint numbers as text, dates as ISO text. */
export interface EquipmentSearchRow {
  atlasEquipmentId: number;
  equipmentNumber: string | null;
  equipmentNumberText: string | null;
  equipmentDescription: string | null;
  /** The Tech ID (V-09). */
  equipmentTagNumber: string | null;
  functionalLocation: string | null;
  atlasFlocId: number | null;
  flocDescription: string | null;
  /** The FLOC above the installation FLOC: the facility drill-down (V-25). */
  parentFunctionalLocation: string | null;
  primaryEquipClass: string | null;
  classCount: number;
  classType: string | null;
  objectType: string | null;
  primaryFlocClass: string | null;
  manufacturer: string | null;
  modelNumber: string | null;
  manufacturerSerialNumber: string | null;
  equipmentUserStatus: string | null;
  userStatusPrimary: string | null;
  profitCenterName: string | null;
  plannerGroup: string | null;
  planningPlant: string | null;
  criticality: string | null;
  recordOrigin: string | null;
  sapSyncStatus: string | null;
  isDeleted: boolean | null;
  isInactive: boolean | null;
  inHeaterPopulation: boolean;
  populationSubgroup: string | null;
  firedUnfired: string | null;
  heatDuty: string | null;
  /** Decision-open requests on the equipment or its FLOC. */
  openRequestCount: number;
  /** Approved requests not yet verified in SAP. */
  pendingSapCount: number;
  /** Rules in force that flag the equipment (APP-5); NULL while no rule in force has run ("not computed", never zero). */
  invalidRuleCount: number | null;
  /** NULL until APP-9a. */
  verificationPct: number | null;
  rebuiltAtUtc: string | null;
}

/** The FLOC an equipment is installed at (usp_equipment_detail set 2). */
export interface InstalledAtRow {
  atlasFlocId: number;
  functionalLocation: string;
  flocDescription: string | null;
  parentFunctionalLocation: string | null;
  profitCenterName: string | null;
  userStatusPrimary: string | null;
  primaryFlocClass: string | null;
  sapSyncStatus: string | null;
}

export interface ClassRow {
  classSeq: number;
  className: string;
  classDescription: string | null;
  isPrimary: boolean;
  sapSyncStatus: string | null;
}

export interface CharacteristicRow {
  className: string;
  characteristic: string;
  description: string | null;
  /** CHAR, NUM, DATE (the SAP definition) or ATLAS (no SAP definition, H-02). */
  dataType: string | null;
  length: number | null;
  decimals: number | null;
  unit: string | null;
  hasValueList: boolean;
  currentValue: string | null;
  sapSyncStatus: string | null;
  hasDefinition: boolean;
}

/** A request on the object that is not closed, with gold's SAP status. */
export interface OpenChangeRow {
  requestId: number;
  requestRef: string;
  requestStatus: string;
  statusGroup: string;
  targetLabel: string;
  targetKey: string;
  oldValue: string | null;
  newValue: string | null;
  sapStatus: string | null;
  requestedAtUtc: string | null;
}

/** The 7 columns of app.vw_field_ownership. */
export interface OwnershipRow {
  fieldOwnershipKey: string;
  entityType: string | null;
  fieldCode: string | null;
  label: string | null;
  responsibleRole: string | null;
  accountableRole: string | null;
  routeId: number | null;
}

/** usp_floc_detail set 1. */
export interface FlocDetailRow {
  atlasFlocId: number;
  functionalLocation: string;
  flocDescription: string | null;
  parentAtlasFlocId: number | null;
  parentFunctionalLocation: string | null;
  functionalLocationCategory: string | null;
  hierarchyDepth: number | null;
  profitCenterName: string | null;
  plannerGroup: string | null;
  userStatusPrimary: string | null;
  latitude: string | null;
  longitude: string | null;
  primaryFlocClass: string | null;
  sapSyncStatus: string | null;
}

/** Equipment installed at a FLOC (usp_floc_detail set 4). */
export interface FlocEquipmentRow {
  atlasEquipmentId: number;
  equipmentNumber: string | null;
  equipmentDescription: string | null;
  equipmentTagNumber: string | null;
  primaryEquipClass: string | null;
  inHeaterPopulation: boolean;
  openRequestCount: number;
}

/** A FLOC directly below (usp_floc_detail set 5). */
export interface FlocChildRow {
  atlasFlocId: number;
  functionalLocation: string;
  flocDescription: string | null;
}

/** One rule in force that applies to the equipment (usp_equipment_detail set 7, app.vw_equipment_rule_status; APP-5). */
export interface RuleStatusRow {
  ruleId: string;
  ruleVersion: number | null;
  ruleName: string | null;
  /** ERROR or WARN. */
  severity: string | null;
  /** CREATE_REQUEST or REPORT_ONLY. */
  requestMode: string | null;
  /** INVALID, VALID or NOT_RUN (the rule has no successful run yet). */
  ruleStatus: string;
  /** The run the status comes from (bigint, as text). */
  runId: string | null;
  checkedAtUtc: string | null;
  resultCount: number;
  resultId: string | null;
  violationDescription: string | null;
  note: string | null;
  currentValue: string | null;
  proposedValue: string | null;
  /** The target the "Fix" button opens the request dialog on; null = nothing a request can change. */
  fixTargetCode: string | null;
  fixTargetLabel: string | null;
  /** The value the dialog starts with (the rule's proposal, or the class to add). */
  fixValue: string | null;
  /** The request made from the result, or the one that suppressed it. */
  requestId: number | null;
  requestRef: string | null;
  requestStatus: string | null;
  requestOutcome: string | null;
}

/** Milliseconds measured inside the function. */
export interface ReadTiming {
  connectMs: number;
  queryMs: number;
  totalMs: number;
}

export interface EquipmentSearchResult {
  rows: EquipmentSearchRow[];
  /** SORTED: every row that matches (all pages). MATCH: the rows returned. */
  totalMatches: number;
  hasMore: boolean;
  /** MATCH: a closeness tier overflowed its cap. */
  truncated: boolean;
  timing: ReadTiming;
  /** Why the read failed; null when it worked. */
  error: string | null;
}

export interface EquipmentDetailResult {
  found: boolean;
  equipment: EquipmentSearchRow | null;
  floc: InstalledAtRow | null;
  classes: ClassRow[];
  characteristics: CharacteristicRow[];
  openChanges: OpenChangeRow[];
  ownership: OwnershipRow[];
  /** APP-5: the rule badges (empty when no rule in force applies). */
  ruleStatus: RuleStatusRow[];
  timing: ReadTiming;
  error: string | null;
}

export interface FlocDetailResult {
  found: boolean;
  floc: FlocDetailRow | null;
  classes: ClassRow[];
  characteristics: CharacteristicRow[];
  equipment: FlocEquipmentRow[];
  children: FlocChildRow[];
  openChanges: OpenChangeRow[];
  timing: ReadTiming;
  error: string | null;
}

// ---------------------------------------------------------------------------
// The columns each row carries. `Record<keyof T, true>` makes the compiler insist that the list names every property.
// ---------------------------------------------------------------------------

const SEARCH_KEYS: Record<keyof EquipmentSearchRow, true> = {
  atlasEquipmentId: true, equipmentNumber: true, equipmentNumberText: true, equipmentDescription: true, equipmentTagNumber: true,
  functionalLocation: true, atlasFlocId: true, flocDescription: true, parentFunctionalLocation: true, primaryEquipClass: true,
  classCount: true, classType: true, objectType: true, primaryFlocClass: true, manufacturer: true, modelNumber: true,
  manufacturerSerialNumber: true, equipmentUserStatus: true, userStatusPrimary: true, profitCenterName: true, plannerGroup: true,
  planningPlant: true, criticality: true, recordOrigin: true, sapSyncStatus: true, isDeleted: true, isInactive: true,
  inHeaterPopulation: true, populationSubgroup: true, firedUnfired: true, heatDuty: true, openRequestCount: true,
  pendingSapCount: true, invalidRuleCount: true, verificationPct: true, rebuiltAtUtc: true,
};

const INSTALLED_KEYS: Record<keyof InstalledAtRow, true> = {
  atlasFlocId: true, functionalLocation: true, flocDescription: true, parentFunctionalLocation: true, profitCenterName: true,
  userStatusPrimary: true, primaryFlocClass: true, sapSyncStatus: true,
};

const CLASS_KEYS: Record<keyof ClassRow, true> = { classSeq: true, className: true, classDescription: true, isPrimary: true, sapSyncStatus: true };

const CHAR_KEYS: Record<keyof CharacteristicRow, true> = {
  className: true, characteristic: true, description: true, dataType: true, length: true, decimals: true, unit: true,
  hasValueList: true, currentValue: true, sapSyncStatus: true, hasDefinition: true,
};

const CHANGE_KEYS: Record<keyof OpenChangeRow, true> = {
  requestId: true, requestRef: true, requestStatus: true, statusGroup: true, targetLabel: true, targetKey: true,
  oldValue: true, newValue: true, sapStatus: true, requestedAtUtc: true,
};

const OWNERSHIP_KEYS: Record<keyof OwnershipRow, true> = {
  fieldOwnershipKey: true, entityType: true, fieldCode: true, label: true, responsibleRole: true, accountableRole: true, routeId: true,
};

const RULE_STATUS_KEYS: Record<keyof RuleStatusRow, true> = {
  ruleId: true, ruleVersion: true, ruleName: true, severity: true, requestMode: true, ruleStatus: true, runId: true,
  checkedAtUtc: true, resultCount: true, resultId: true, violationDescription: true, note: true, currentValue: true,
  proposedValue: true, fixTargetCode: true, fixTargetLabel: true, fixValue: true, requestId: true, requestRef: true,
  requestStatus: true, requestOutcome: true,
};

const FLOC_DETAIL_KEYS: Record<keyof FlocDetailRow, true> = {
  atlasFlocId: true, functionalLocation: true, flocDescription: true, parentAtlasFlocId: true, parentFunctionalLocation: true,
  functionalLocationCategory: true, hierarchyDepth: true, profitCenterName: true, plannerGroup: true, userStatusPrimary: true,
  latitude: true, longitude: true, primaryFlocClass: true, sapSyncStatus: true,
};

const FLOC_EQUIPMENT_KEYS: Record<keyof FlocEquipmentRow, true> = {
  atlasEquipmentId: true, equipmentNumber: true, equipmentDescription: true, equipmentTagNumber: true, primaryEquipClass: true,
  inHeaterPopulation: true, openRequestCount: true,
};

const FLOC_CHILD_KEYS: Record<keyof FlocChildRow, true> = { atlasFlocId: true, functionalLocation: true, flocDescription: true };

/** Exposed for the unit test: how many columns each row type carries (the contract sizes). */
export const COLUMN_COUNTS = {
  search: Object.keys(SEARCH_KEYS).length,
  installedAt: Object.keys(INSTALLED_KEYS).length,
  classRow: Object.keys(CLASS_KEYS).length,
  characteristic: Object.keys(CHAR_KEYS).length,
  openChange: Object.keys(CHANGE_KEYS).length,
  ownership: Object.keys(OWNERSHIP_KEYS).length,
  ruleStatus: Object.keys(RULE_STATUS_KEYS).length,
  flocDetail: Object.keys(FLOC_DETAIL_KEYS).length,
} as const;

/** The 20 columns a filter box may filter on; must equal @filter_cols of app.usp_equipment_search (snake_case there). */
export const FILTER_COLUMNS = [
  'equipmentNumberText', 'equipmentDescription', 'equipmentTagNumber', 'functionalLocation', 'flocDescription',
  'parentFunctionalLocation', 'primaryEquipClass', 'classType', 'objectType', 'primaryFlocClass', 'manufacturer',
  'modelNumber', 'manufacturerSerialNumber', 'equipmentUserStatus', 'userStatusPrimary', 'profitCenterName',
  'plannerGroup', 'planningPlant', 'criticality', 'firedUnfired',
] as const;

// ---------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------

const snakeToCamel = (name: string): string =>
  name.replace(/_([a-z0-9])/g, (_match, c: string) => c.toUpperCase());

const camelToSnake = (name: string): string =>
  name.replace(/[A-Z]/g, (c) => `_${c.toLowerCase()}`);

/** What a database value looks like to the browser: no undefined, dates as ISO text, bigint as text. */
function plain(value: unknown): unknown {
  if (value === undefined || value === null) return null;
  if (value instanceof Date) return value.toISOString();
  if (typeof value === 'bigint') return value.toString();
  return value;
}

/** One database row (snake_case) as the typed row: exactly the listed keys, nothing else. */
function mapRow<T>(raw: Record<string, unknown>, keys: Record<keyof T, true>): T {
  const byCamel = new Map<string, unknown>();
  for (const [name, value] of Object.entries(raw)) byCamel.set(snakeToCamel(name), value);
  const out: Record<string, unknown> = {};
  for (const key of Object.keys(keys)) out[key] = plain(byCamel.get(key));
  return out as T;
}

const elapsed = (since: number): number => Math.round(performance.now() - since);

/**
 * A failure comes back INSIDE the answer (`error`), it is not thrown. Found 15 Nov: when
 * `getEquipmentDetail` failed on the deployed app the browser received only the platform's
 * "InternalError: An internal execution error occured during function execution", never the
 * message we had thrown, so the cause was invisible. `sqlPing` and `storageProbe` already work
 * this way. The frontend turns `error` back into an exception (`equipment-api.ts`).
 */
function errorText(name: string, err: unknown): string {
  const raw = err instanceof Error ? err.message : String(err);
  const text = raw.length > 400 ? `${raw.slice(0, 400)}…` : raw;
  console.error(`${name} failed: ${text}`);
  return text;
}

/**
 * What a refused input looked like, for the error text: its kind and, for a plain value, a short
 * rendering (an object shows only its key names). Added 15 Nov: the detail read refused an id
 * that the browser said it sent as a number, and the bare refusal could not tell which side was wrong.
 */
function received(value: unknown): string {
  if (value === null) return 'null';
  if (typeof value === 'object') return `an object with the keys ${Object.keys(value).slice(0, 8).join(', ') || '(none)'}`;
  if (typeof value === 'function') return 'a function';
  return `${typeof value} ${String(value).slice(0, 30)}`;
}

const failedTiming = (since: number): ReadTiming => ({ connectMs: 0, queryMs: 0, totalMs: elapsed(since) });

function requireCaller(accessToken: string | null | undefined): void {
  if (callerId(accessToken).status !== 'OK') {
    throw new Error('You are not signed in, so the equipment cannot be read.');
  }
}

/** Opens a connection as the app identity, runs the work, always closes it. */
async function withPool<T>(
  getSqlToken: () => string,
  work: (pool: ConnectionPool) => Promise<T>
): Promise<{ value: T; timing: ReadTiming }> {
  const started = performance.now();
  let token: string | undefined;
  let pool: ConnectionPool | undefined;
  try {
    token = getSqlToken();
    const connectStart = performance.now();
    pool = await openPool(token);
    const connectMs = elapsed(connectStart);

    const queryStart = performance.now();
    const value = await work(pool);
    const queryMs = elapsed(queryStart);

    return { value, timing: { connectMs, queryMs, totalMs: elapsed(started) } };
  } catch (err) {
    const info = describeSqlError(err, token);
    throw new Error(
      `Could not read the equipment (${info.number ?? 'no error number'}): ${info.message}${info.hint ? ` ${info.hint}` : ''}`
    );
  } finally {
    if (pool) await pool.close().catch(() => undefined);
  }
}

// ---------------------------------------------------------------------------
// searchEquipment
// ---------------------------------------------------------------------------

/**
 * What the screen asks. Column names are the camelCase names of the row (`equipmentTagNumber`); the procedure checks
 * them against its own lists, this function only makes sure they are plain identifiers before they become column names.
 */
export interface SearchRequest {
  /** MATCH (closest first) or SORTED (one column order, page by page). */
  mode: string;
  searchColumn: string;
  searchText: string;
  /** Only equipment whose parent FLOC is this one; empty = all. */
  facility: string;
  sortColumn: string;
  /** asc or desc. */
  sortDirection: string;
  offset: number;
  pageSize: number;
  /** POV_HEATER (the heater population, the default) or ALL (all ORCM; needs a filter, D-34). */
  population: string;
  /** The filter boxes: JSON text of [{column, text}] with camelCase column names; empty = none (CR-1). */
  filtersJson: string;
}

const COLUMN_NAME = /^[a-z][A-Za-z0-9]{0,39}$/;
export const MAX_PAGE_SIZE = 100;
const MAX_OFFSET = 1_000_000;
const MAX_FILTERS = 20;

interface CheckedSearch {
  mode: 'MATCH' | 'SORTED';
  searchColumn: string;
  searchText: string;
  facility: string;
  sortColumn: string;
  sortDirection: 'ASC' | 'DESC';
  offset: number;
  pageSize: number;
  population: 'POV_HEATER' | 'ALL';
  /** JSON with snake_case column names, or null. */
  filtersJson: string | null;
}

function text(label: string, value: unknown, max: number): string {
  if (typeof value !== 'string') throw new Error(`Invalid search: ${label} must be text.`);
  const trimmed = value.trim();
  if (trimmed.length > max) throw new Error(`Invalid search: ${label} is longer than ${max} characters.`);
  return trimmed;
}

function column(label: string, value: unknown): string {
  if (typeof value !== 'string' || !COLUMN_NAME.test(value)) {
    throw new Error(`Invalid search: ${label} is not a column name.`);
  }
  return camelToSnake(value);
}

function whole(label: string, value: unknown, min: number, max: number): number {
  if (typeof value !== 'number' || !Number.isInteger(value) || value < min || value > max) {
    throw new Error(`Invalid search: ${label} must be a whole number from ${min} to ${max}.`);
  }
  return value;
}

/** The filter boxes: a list of {column, text}; columns are turned into snake_case. The procedure holds the column list. */
export function checkFilters(value: unknown): string | null {
  const raw = text('the filters', value ?? '', 4000);
  if (raw === '') return null;
  let list: unknown;
  try {
    list = JSON.parse(raw);
  } catch {
    throw new Error('Invalid search: the filters are not JSON.');
  }
  if (!Array.isArray(list)) throw new Error('Invalid search: the filters must be a list.');
  if (list.length > MAX_FILTERS) throw new Error(`Invalid search: at most ${MAX_FILTERS} filters.`);
  const out = list.map((f: unknown) => {
    const entry = f as { column?: unknown; text?: unknown };
    return { column: column('a filter column', entry?.column), text: text('a filter text', entry?.text, 100) };
  });
  return JSON.stringify(out);
}

/** Input checks only. The search rules (which columns, order, caps, population) are the procedure's. */
export function checkSearch(request: SearchRequest): CheckedSearch {
  const mode = text('mode', request.mode, 8).toUpperCase();
  if (mode !== 'MATCH' && mode !== 'SORTED') throw new Error('Invalid search: mode must be MATCH or SORTED.');
  const direction = text('sort direction', request.sortDirection, 4).toUpperCase();
  if (direction !== 'ASC' && direction !== 'DESC') throw new Error('Invalid search: sort direction must be asc or desc.');
  const population = text('population', request.population ?? 'POV_HEATER', 12).toUpperCase() || 'POV_HEATER';
  if (population !== 'POV_HEATER' && population !== 'ALL') throw new Error('Invalid search: population must be POV_HEATER or ALL.');
  return {
    mode,
    searchColumn: column('search column', request.searchColumn),
    searchText: text('search text', request.searchText, 100),
    facility: text('facility', request.facility, 40),
    sortColumn: column('sort column', request.sortColumn),
    sortDirection: direction,
    offset: whole('offset', request.offset, 0, MAX_OFFSET),
    pageSize: whole('page size', request.pageSize, 1, MAX_PAGE_SIZE),
    population,
    filtersJson: checkFilters(request.filtersJson),
  };
}

const isOn = (value: unknown): boolean => value === true || value === 1;

export async function runEquipmentSearch(
  request: SearchRequest,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<EquipmentSearchResult> {
  const started = performance.now();
  try {
    return await searchOrThrow(request, accessToken, getSqlToken);
  } catch (err) {
    return { rows: [], totalMatches: 0, hasMore: false, truncated: false, timing: failedTiming(started), error: errorText('searchEquipment', err) };
  }
}

async function searchOrThrow(
  request: SearchRequest,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<EquipmentSearchResult> {
  requireCaller(accessToken);
  const p = checkSearch(request);

  const { value, timing } = await withPool(getSqlToken, (pool) =>
    pool
      .request()
      .input('mode', sql.VarChar(8), p.mode)
      .input('search_column', sql.VarChar(40), p.searchColumn)
      .input('search_text', sql.NVarChar(100), p.searchText)
      .input('facility', sql.NVarChar(40), p.facility)
      .input('sort_column', sql.VarChar(40), p.sortColumn)
      .input('sort_direction', sql.VarChar(4), p.sortDirection)
      .input('offset', sql.Int, p.offset)
      .input('page_size', sql.Int, p.pageSize)
      .input('filters_json', sql.NVarChar(4000), p.filtersJson)
      .input('population', sql.VarChar(12), p.population)
      .output('total_matches', sql.Int)
      .output('has_more', sql.Bit)
      .output('truncated', sql.Bit)
      .execute<Record<string, unknown>>('app.usp_equipment_search')
  );

  const rows = (value.recordset ?? []).map((r) => mapRow<EquipmentSearchRow>(r, SEARCH_KEYS));
  const out = (value.output ?? {}) as Record<string, unknown>;
  console.log(`searchEquipment: mode=${p.mode} population=${p.population} rows=${rows.length} totalMs=${timing.totalMs}`);
  return {
    rows,
    totalMatches: typeof out['total_matches'] === 'number' ? out['total_matches'] : rows.length,
    hasMore: isOn(out['has_more']),
    truncated: isOn(out['truncated']),
    timing,
    error: null,
  };
}

// ---------------------------------------------------------------------------
// getEquipmentDetail, getFlocDetail
// ---------------------------------------------------------------------------

/** ATLAS ids are int; negative ids are the dev mirror's synthetic rows (D-32). */
function atlasId(label: string, value: unknown): number {
  if (typeof value !== 'number' || !Number.isInteger(value) || value < -2_147_483_648 || value > 2_147_483_647) {
    throw new Error(`Invalid request: ${label} must be a whole number (received ${received(value)}).`);
  }
  return value;
}

export async function runEquipmentDetail(
  atlasEquipmentId: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<EquipmentDetailResult> {
  const started = performance.now();
  try {
    requireCaller(accessToken);
    const id = atlasId('the ATLAS equipment id', atlasEquipmentId);
    const { value, timing } = await withPool(getSqlToken, (pool) =>
      pool.request().input('atlas_equipment_id', sql.Int, id).execute<Record<string, unknown>>('app.usp_equipment_detail')
    );
    // Seven result sets, always in this order (db/procs/usp_equipment_detail.sql).
    const sets = (value.recordsets ?? []) as unknown as Record<string, unknown>[][];
    const head = sets[0]?.[0];
    const flocRow = sets[1]?.[0];
    const result: EquipmentDetailResult = {
      found: head !== undefined,
      equipment: head ? mapRow<EquipmentSearchRow>(head, SEARCH_KEYS) : null,
      floc: flocRow ? mapRow<InstalledAtRow>(flocRow, INSTALLED_KEYS) : null,
      classes: (sets[2] ?? []).map((r) => mapRow<ClassRow>(r, CLASS_KEYS)),
      characteristics: (sets[3] ?? []).map((r) => mapRow<CharacteristicRow>(r, CHAR_KEYS)),
      openChanges: (sets[4] ?? []).map((r) => mapRow<OpenChangeRow>(r, CHANGE_KEYS)),
      ownership: (sets[5] ?? []).map((r) => mapRow<OwnershipRow>(r, OWNERSHIP_KEYS)),
      ruleStatus: (sets[6] ?? []).map((r) => mapRow<RuleStatusRow>(r, RULE_STATUS_KEYS)),
      timing,
      error: null,
    };
    console.log(`getEquipmentDetail: found=${result.found} characteristics=${result.characteristics.length} rules=${result.ruleStatus.length} totalMs=${timing.totalMs}`);
    return result;
  } catch (err) {
    return {
      found: false, equipment: null, floc: null, classes: [], characteristics: [], openChanges: [], ownership: [], ruleStatus: [],
      timing: failedTiming(started), error: errorText('getEquipmentDetail', err),
    };
  }
}

export async function runFlocDetail(
  atlasFlocId: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<FlocDetailResult> {
  const started = performance.now();
  try {
    requireCaller(accessToken);
    const id = atlasId('the ATLAS FLOC id', atlasFlocId);
    const { value, timing } = await withPool(getSqlToken, (pool) =>
      pool.request().input('atlas_floc_id', sql.Int, id).execute<Record<string, unknown>>('app.usp_floc_detail')
    );
    // Six result sets, always in this order (db/procs/usp_floc_detail.sql).
    const sets = (value.recordsets ?? []) as unknown as Record<string, unknown>[][];
    const head = sets[0]?.[0];
    const result: FlocDetailResult = {
      found: head !== undefined,
      floc: head ? mapRow<FlocDetailRow>(head, FLOC_DETAIL_KEYS) : null,
      classes: (sets[1] ?? []).map((r) => mapRow<ClassRow>(r, CLASS_KEYS)),
      characteristics: (sets[2] ?? []).map((r) => mapRow<CharacteristicRow>(r, CHAR_KEYS)),
      equipment: (sets[3] ?? []).map((r) => mapRow<FlocEquipmentRow>(r, FLOC_EQUIPMENT_KEYS)),
      children: (sets[4] ?? []).map((r) => mapRow<FlocChildRow>(r, FLOC_CHILD_KEYS)),
      openChanges: (sets[5] ?? []).map((r) => mapRow<OpenChangeRow>(r, CHANGE_KEYS)),
      timing,
      error: null,
    };
    console.log(`getFlocDetail: found=${result.found} equipment=${result.equipment.length} totalMs=${timing.totalMs}`);
    return result;
  } catch (err) {
    return {
      found: false, floc: null, classes: [], characteristics: [], equipment: [], children: [], openChanges: [],
      timing: failedTiming(started), error: errorText('getFlocDetail', err),
    };
  }
}
