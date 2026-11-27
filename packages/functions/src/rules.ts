/**
 * The rule reads behind screen S-9 (APP-5; FINAL_PLAN_2.0/04 section 4 and 5; POC-APP-15: everyone may read the rules
 * and their SQL). Until the data engineer's rules engine lands, the rules live in the app's stand-in engine (schema dev),
 * which runs them over his seed (MIG-9, PLAN_3.0/03 section 4.5); the screens say so.
 *
 *   listRules          -> app.usp_rule_catalog   (the catalogue, and what the caller may do in the editor later)
 *   getRuleDefinition  -> app.usp_rule_get       (one version with its SQL text, the versions, the runs; since MIG-7 also
 *                                                what the caller may do with the rule and the version's test fixtures)
 *   getRuleResults     -> app.usp_rule_results   (what one run found, a page at a time)
 *
 * Thin, like every function (D-03): check the inputs, find out who is calling from the verified token, run ONE
 * procedure, hand the answer back. Nothing is written. Counts only in the log: a result row can be client data.
 */
import sql from 'mssql';

import { act, InputError, invalid, num, on, str, text, whole, word, type Envelope, type Row, type Timing } from './runner.js';

// ---------------------------------------------------------------------------
// The answers
// ---------------------------------------------------------------------------

/** One rule of the catalogue (app.vw_rule_catalog, 09 section 9.2). */
export interface RuleCatalogRow {
  ruleId: string;
  /** PUBLISHED (a version in force), DRAFT or RETIRED. */
  catalogStatus: string;
  shownVersion: number | null;
  currentVersion: number | null;
  latestVersion: number | null;
  hasDraft: boolean;
  ruleName: string | null;
  description: string | null;
  entityType: string | null;
  /** ERROR or WARN. */
  severity: string | null;
  /** CREATE_REQUEST ("Auto-route") or REPORT_ONLY ("Manual (report only)"), V-17. */
  requestMode: string | null;
  ownerGroup: string | null;
  resolutionGroup: string | null;
  /** Comma list of class codes; '*' = every class. */
  classes: string | null;
  testedAtUtc: string | null;
  testedBy: string | null;
  publishedAtUtc: string | null;
  publishedBy: string | null;
  lastRunId: string | null;
  lastRunStatus: string | null;
  lastRunAtUtc: string | null;
  lastRunError: string | null;
  validRunId: string | null;
  validRunAtUtc: string | null;
  resultCount: number | null;
  objectCount: number | null;
  requestsCreated: number | null;
  requestsSuppressed: number | null;
}

export interface ListRulesResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  /** DEV (the app's stand-in engine over the data engineer's seed) or RULES (his rules engine). */
  rulesSource: string | null;
  canEditRules: boolean;
  canPublishRules: boolean;
  canRunRules: boolean;
  rules: RuleCatalogRow[];
}

export interface RuleVersion {
  ruleId: string;
  ruleVersion: number;
  ruleName: string | null;
  description: string | null;
  entityType: string | null;
  severity: string | null;
  requestMode: string | null;
  /** The rule's SQL, in full. */
  queryText: string | null;
  queryHash: string | null;
  /** DRAFT, TESTED, PUBLISHED or RETIRED. */
  status: string | null;
  testedHash: string | null;
  testRowCount: number | null;
  /** PASSED or FAILED: the three checks of the last test (handoff 7.2; MIG-9). */
  testCheckStatus: string | null;
  testCheckMessage: string | null;
  /** PASSED or FAILED: the fixtures of the last test (MIG-9). */
  fixtureStatus: string | null;
  testedBy: string | null;
  testedAtUtc: string | null;
  effectiveFromUtc: string | null;
  effectiveToUtc: string | null;
  ownerGroup: string | null;
  resolutionGroup: string | null;
  changeReason: string | null;
  createdBy: string | null;
  createdAtUtc: string | null;
  updatedBy: string | null;
  updatedAtUtc: string | null;
  publishedBy: string | null;
  publishedAtUtc: string | null;
  isInForce: boolean;
  /** The test was of exactly this text (tested_hash = query_hash). */
  testIsCurrent: boolean;
  /** DEV (the app's stand-in engine) or RULES (the data engineer's). */
  rulesSource: string | null;
}

export interface RuleClassRow {
  entityType: string;
  classCode: string;
}

export interface RuleVersionSummary {
  ruleVersion: number;
  status: string | null;
  changeReason: string | null;
  updatedBy: string | null;
  updatedAtUtc: string | null;
  publishedBy: string | null;
  publishedAtUtc: string | null;
  effectiveFromUtc: string | null;
  effectiveToUtc: string | null;
  queryHash: string | null;
  isInForce: boolean;
}

/** One DETECT run of the rule (app.vw_dq_exception_summary). Run ids are bigint: text. */
export interface RuleRunRow {
  runId: string;
  ruleVersion: number | null;
  triggerSource: string | null;
  runStatus: string | null;
  startedAtUtc: string | null;
  completedAtUtc: string | null;
  durationMs: number | null;
  errorMessage: string | null;
  resultCount: number;
  objectCount: number;
  inPopulation: number;
  outsidePopulation: number;
  requestsCreated: number;
  requestsSuppressed: number;
  notTurned: number;
  notProcessed: number;
  sampleAtlasIds: string | null;
}

/** What the caller may do with this rule (usp_rule_get set 5, app.fn_rule_rights; MIG-7). */
export interface RuleRights {
  mayEdit: boolean;
  mayPreview: boolean;
  mayPublish: boolean;
  isAdmin: boolean;
  /** The DRAFT / TESTED version above the published ones; null = none. */
  openDraftVersion: number | null;
}

/** An object the test checks, in the data engineer's rules.rule_fixture shape (DA-57; usp_rule_get set 6; MIG-9). */
export interface RuleFixtureRow {
  /** EQUIPMENT or FLOC. */
  entityType: string;
  atlasEntityId: number;
  /** VIOLATES (the rule must flag it) or PASSES (it must not). */
  expectedOutcome: string;
  note: string | null;
}

export interface RuleDefinitionResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  found: boolean;
  version: RuleVersion | null;
  classes: RuleClassRow[];
  versions: RuleVersionSummary[];
  runs: RuleRunRow[];
  rights: RuleRights;
  fixtures: RuleFixtureRow[];
}

/** One result of a run (usp_rule_results set 2). Ids that are bigint come as text. */
export interface RuleResultRow {
  resultId: string;
  entityType: string;
  atlasEntityId: number;
  objectNumber: string | null;
  techId: string | null;
  objectDescription: string | null;
  functionalLocation: string | null;
  profitCenterName: string | null;
  inHeaterPopulation: boolean;
  targetTable: string | null;
  columnName: string | null;
  className: string | null;
  characteristicName: string | null;
  currentValue: string | null;
  proposedValue: string | null;
  violationDescription: string | null;
  note: string | null;
  requestMode: string | null;
  /** app.rule_result_request outcome; null = not processed (or a report-only rule). */
  outcome: string | null;
  requestId: number | null;
  requestRef: string | null;
  requestStatus: string | null;
}

export interface RuleResultsResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  /** null = the rule has never run successfully. */
  runId: string | null;
  ruleVersion: number | null;
  runStatus: string | null;
  startedAtUtc: string | null;
  completedAtUtc: string | null;
  totalRows: number;
  hasMore: boolean;
  rows: RuleResultRow[];
}

// ---------------------------------------------------------------------------
// Input checks (types and sizes only; the procedures hold every rule)
// ---------------------------------------------------------------------------

export const RULE_ID = /^[A-Za-z0-9_.-]{1,64}$/;
export const POPULATIONS = ['ALL', 'POV_HEATER'] as const;
export const MAX_RESULTS_PAGE = 200;
/** Rule run ids are bigint; they travel as text so no digit is lost. 0 or empty = the default. */
const RUN_ID = /^-?\d{1,19}$/;

export function checkRuleId(value: unknown): string {
  const id = text('The rule id', value, 64, true);
  if (!RULE_ID.test(id)) throw new InputError('The rule id may hold letters, digits, _ . and - only.');
  return id;
}

export interface ResultsInput {
  ruleId: string;
  /** A run id as text; empty or "0" = the latest successful run. */
  runId: string;
  population: string;
  offset: number;
  pageSize: number;
}

export function checkResults(input: ResultsInput): { ruleId: string; runId: string | null; population: string; offset: number; pageSize: number } {
  const runText = text('The run id', input.runId ?? '', 20);
  if (runText !== '' && !RUN_ID.test(runText)) throw new InputError('The run id must be a whole number.');
  return {
    ruleId: checkRuleId(input.ruleId),
    runId: runText === '' || runText === '0' ? null : runText,
    population: word('The population', input.population || 'ALL', POPULATIONS),
    offset: whole('The offset', input.offset, 0, 1_000_000),
    pageSize: whole('The page size', input.pageSize, 1, MAX_RESULTS_PAGE),
  };
}

// ---------------------------------------------------------------------------
// Row readers
// ---------------------------------------------------------------------------

const idText = (v: unknown): string | null => (v === null || v === undefined ? null : typeof v === 'bigint' ? v.toString() : String(v));
const count = (v: unknown): number => num(v) ?? 0;

function catalogRow(r: Row): RuleCatalogRow {
  return {
    ruleId: str(r['rule_id']) ?? '',
    catalogStatus: str(r['catalog_status']) ?? '',
    shownVersion: num(r['shown_version']),
    currentVersion: num(r['current_version']),
    latestVersion: num(r['latest_version']),
    hasDraft: on(r['has_draft']),
    ruleName: str(r['rule_name']),
    description: str(r['description']),
    entityType: str(r['entity_type']),
    severity: str(r['severity']),
    requestMode: str(r['request_mode']),
    ownerGroup: str(r['owner_group']),
    resolutionGroup: str(r['resolution_group']),
    classes: str(r['classes']),
    testedAtUtc: str(r['tested_at_utc']),
    testedBy: str(r['tested_by']),
    publishedAtUtc: str(r['published_at_utc']),
    publishedBy: str(r['published_by']),
    lastRunId: idText(r['last_run_id']),
    lastRunStatus: str(r['last_run_status']),
    lastRunAtUtc: str(r['last_run_at_utc']),
    lastRunError: str(r['last_run_error']),
    validRunId: idText(r['valid_run_id']),
    validRunAtUtc: str(r['valid_run_at_utc']),
    resultCount: num(r['result_count']),
    objectCount: num(r['object_count']),
    requestsCreated: num(r['requests_created']),
    requestsSuppressed: num(r['requests_suppressed']),
  };
}

function versionRow(r: Row): RuleVersion {
  return {
    ruleId: str(r['rule_id']) ?? '',
    ruleVersion: num(r['rule_version']) ?? 0,
    ruleName: str(r['rule_name']),
    description: str(r['description']),
    entityType: str(r['entity_type']),
    severity: str(r['severity']),
    requestMode: str(r['request_mode']),
    queryText: str(r['query_text']),
    queryHash: str(r['query_hash']),
    status: str(r['status']),
    testedHash: str(r['tested_hash']),
    testRowCount: num(r['test_row_count']),
    testCheckStatus: str(r['test_check_status']),
    testCheckMessage: str(r['test_check_message']),
    fixtureStatus: str(r['fixture_status']),
    testedBy: str(r['tested_by']),
    testedAtUtc: str(r['tested_at_utc']),
    effectiveFromUtc: str(r['effective_from_utc']),
    effectiveToUtc: str(r['effective_to_utc']),
    ownerGroup: str(r['owner_group']),
    resolutionGroup: str(r['resolution_group']),
    changeReason: str(r['change_reason']),
    createdBy: str(r['created_by']),
    createdAtUtc: str(r['created_at_utc']),
    updatedBy: str(r['updated_by']),
    updatedAtUtc: str(r['updated_at_utc']),
    publishedBy: str(r['published_by']),
    publishedAtUtc: str(r['published_at_utc']),
    isInForce: on(r['is_in_force']),
    testIsCurrent: on(r['test_is_current']),
    rulesSource: str(r['rules_source']),
  };
}

function runRow(r: Row): RuleRunRow {
  return {
    runId: idText(r['run_id']) ?? '',
    ruleVersion: num(r['rule_version']),
    triggerSource: str(r['trigger_source']),
    runStatus: str(r['run_status']),
    startedAtUtc: str(r['started_at_utc']),
    completedAtUtc: str(r['completed_at_utc']),
    durationMs: num(r['duration_ms']),
    errorMessage: str(r['error_message']),
    resultCount: count(r['result_count']),
    objectCount: count(r['object_count']),
    inPopulation: count(r['in_population']),
    outsidePopulation: count(r['outside_population']),
    requestsCreated: count(r['requests_created']),
    requestsSuppressed: count(r['requests_suppressed']),
    notTurned: count(r['not_turned']),
    notProcessed: count(r['not_processed']),
    sampleAtlasIds: str(r['sample_atlas_ids']),
  };
}

function resultRow(r: Row): RuleResultRow {
  return {
    resultId: idText(r['result_id']) ?? '',
    entityType: str(r['entity_type']) ?? '',
    atlasEntityId: num(r['atlas_entity_id']) ?? 0,
    objectNumber: str(r['object_number']),
    techId: str(r['tech_id']),
    objectDescription: str(r['object_description']),
    functionalLocation: str(r['functional_location']),
    profitCenterName: str(r['profit_center_name']),
    inHeaterPopulation: on(r['in_heater_population']),
    targetTable: str(r['target_table']),
    columnName: str(r['column_name']),
    className: str(r['class_name']),
    characteristicName: str(r['characteristic_name']),
    currentValue: str(r['current_value']),
    proposedValue: str(r['proposed_value']),
    violationDescription: str(r['violation_description']),
    note: str(r['note']),
    requestMode: str(r['request_mode']),
    outcome: str(r['outcome']),
    requestId: num(r['request_id']),
    requestRef: str(r['request_ref']),
    requestStatus: str(r['request_status']),
  };
}

function fixtureRow(r: Row): RuleFixtureRow {
  return {
    entityType: str(r['entity_type']) ?? '',
    atlasEntityId: num(r['atlas_entity_id']) ?? 0,
    expectedOutcome: str(r['expected_outcome']) ?? '',
    note: str(r['note']),
  };
}

function rightsRow(r: Row | undefined): RuleRights {
  if (!r) return { ...NO_RIGHTS };
  return {
    mayEdit: on(r['may_edit']),
    mayPreview: on(r['may_preview']),
    mayPublish: on(r['may_publish']),
    isAdmin: on(r['is_admin']),
    openDraftVersion: num(r['open_draft_version']),
  };
}

/** Exposed for the unit test: the shapes the procedures must keep. */
export const ROW_READERS = { catalogRow, versionRow, runRow, resultRow, fixtureRow } as const;

// ---------------------------------------------------------------------------
// The functions
// ---------------------------------------------------------------------------

const EMPTY_LIST = { rulesSource: null, canEditRules: false, canPublishRules: false, canRunRules: false, rules: [] as RuleCatalogRow[] };

export async function runListRules(accessToken: string | null | undefined, getSqlToken: () => string): Promise<ListRulesResult> {
  return act('listRules', 'read the rules', accessToken, getSqlToken, { ...EMPTY_LIST } as Omit<ListRulesResult, keyof Envelope>, async (pool, email) => {
    const r = await pool.request().input('actor_email', sql.NVarChar(256), email).execute<Row>('app.usp_rule_catalog');
    const sets = (r.recordsets ?? []) as Row[][];
    const head = sets[0]?.[0];
    const rules = (sets[1] ?? []).map(catalogRow);
    console.log(`listRules: rules=${rules.length}`);
    return {
      rulesSource: str(head?.['rules_source']),
      canEditRules: on(head?.['can_edit_rules']),
      canPublishRules: on(head?.['can_publish_rules']),
      canRunRules: on(head?.['can_run_rules']),
      rules,
    };
  });
}

const NO_RIGHTS: RuleRights = { mayEdit: false, mayPreview: false, mayPublish: false, isAdmin: false, openDraftVersion: null };
const EMPTY_DEFINITION = {
  found: false,
  version: null,
  classes: [] as RuleClassRow[],
  versions: [] as RuleVersionSummary[],
  runs: [] as RuleRunRow[],
  rights: NO_RIGHTS,
  fixtures: [] as RuleFixtureRow[],
};

export async function runRuleDefinition(
  ruleId: string,
  ruleVersion: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<RuleDefinitionResult> {
  const started = performance.now();
  let id: string;
  let version: number | null;
  try {
    id = checkRuleId(ruleId);
    const v = whole('The rule version', ruleVersion ?? 0, 0, 1_000_000);
    version = v === 0 ? null : v;
  } catch (err) {
    return invalid(err, started, { ...EMPTY_DEFINITION });
  }
  return act('getRuleDefinition', 'read the rule', accessToken, getSqlToken, { ...EMPTY_DEFINITION } as Omit<RuleDefinitionResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('rule_id', sql.NVarChar(64), id)
      .input('rule_version', sql.Int, version)
      .execute<Row>('app.usp_rule_get');
    const sets = (r.recordsets ?? []) as Row[][];
    const head = sets[0]?.[0];
    return {
      found: head !== undefined,
      version: head ? versionRow(head) : null,
      classes: (sets[1] ?? []).map((c) => ({ entityType: str(c['entity_type']) ?? '', classCode: str(c['class_code']) ?? '' })),
      versions: (sets[2] ?? []).map((v) => ({
        ruleVersion: num(v['rule_version']) ?? 0,
        status: str(v['status']),
        changeReason: str(v['change_reason']),
        updatedBy: str(v['updated_by']),
        updatedAtUtc: str(v['updated_at_utc']),
        publishedBy: str(v['published_by']),
        publishedAtUtc: str(v['published_at_utc']),
        effectiveFromUtc: str(v['effective_from_utc']),
        effectiveToUtc: str(v['effective_to_utc']),
        queryHash: str(v['query_hash']),
        isInForce: on(v['is_in_force']),
      })),
      runs: (sets[3] ?? []).map(runRow),
      rights: rightsRow(sets[4]?.[0]),
      fixtures: (sets[5] ?? []).map(fixtureRow),
    };
  });
}

const EMPTY_RESULTS = {
  runId: null,
  ruleVersion: null,
  runStatus: null,
  startedAtUtc: null,
  completedAtUtc: null,
  totalRows: 0,
  hasMore: false,
  rows: [] as RuleResultRow[],
};

export async function runRuleResults(
  input: ResultsInput,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<RuleResultsResult> {
  const started = performance.now();
  let c: ReturnType<typeof checkResults>;
  try {
    c = checkResults(input);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_RESULTS });
  }
  return act('getRuleResults', 'read the rule results', accessToken, getSqlToken, { ...EMPTY_RESULTS } as Omit<RuleResultsResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('rule_id', sql.NVarChar(64), c.ruleId)
      .input('run_id', sql.BigInt, c.runId)
      .input('population', sql.NVarChar(12), c.population)
      .input('offset', sql.Int, c.offset)
      .input('page_size', sql.Int, c.pageSize)
      .execute<Row>('app.usp_rule_results');
    const sets = (r.recordsets ?? []) as Row[][];
    const head = sets[0]?.[0];
    const rows = (sets[1] ?? []).map(resultRow);
    console.log(`getRuleResults: rows=${rows.length}`);
    return {
      runId: idText(head?.['run_id']),
      ruleVersion: num(head?.['rule_version']),
      runStatus: str(head?.['run_status']),
      startedAtUtc: str(head?.['started_at_utc']),
      completedAtUtc: str(head?.['completed_at_utc']),
      totalRows: count(head?.['total_rows']),
      hasMore: on(head?.['has_more']),
      rows,
    };
  });
}

