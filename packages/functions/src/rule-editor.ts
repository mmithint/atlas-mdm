/**
 * The rule editor's writes and the rule runs (MIG-7 / APP-6, MIG-9; PLAN_3.0/03 section 4.5). Until the data engineer's
 * rules engine lands, the procedures behind them call the app's stand-in engine, which runs over his seed; then they call
 * his engine with the same parameters (his handoff 5.3) and nothing here changes.
 *
 *   saveRuleDraft    -> app.usp_rule_save_draft   (create a rule, or change its one open draft)
 *   testRule         -> app.usp_rule_test         (run a draft's checks: SQL, tokens, columns, DA-14, fixtures)
 *   previewRule      -> app.usp_rule_preview      (what the rule would find and which requests it would create; nothing is stored)
 *   publishRule      -> app.usp_rule_publish      (a tested version goes into force)
 *   retireRule       -> app.usp_rule_retire       (the version in force stops)
 *   runRulesNow      -> app.usp_rules_run_now     (admin: a DETECT run now, then its findings become requests)
 *   validateChanges  -> app.usp_request_validate  (the advisory check of the submit dialog, D-38)
 *
 * Thin, like every function (D-03): check types and sizes, find out who is calling from the verified token, run ONE
 * procedure, hand the answer back. Who may do what is decided by the procedures (app.fn_rule_rights). Counts only in
 * the log: a finding can be client data.
 */
import sql from 'mssql';

import { RULE_ID } from './rules.js';
import { act, InputError, invalid, num, orNull, str, text, whole, word, type Envelope, type Row, type Timing } from './runner.js';

// ---------------------------------------------------------------------------
// The answers
// ---------------------------------------------------------------------------

export interface SaveRuleDraftResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  ruleId: string | null;
  ruleVersion: number | null;
  /** DRAFT, or TESTED when only the description changed after a passing test. */
  ruleStatus: string | null;
}

/** One row a rule found (the 8 contract columns, the optional ones and what the engine adds). */
export interface RuleFindingRow {
  entityType: string;
  atlasEntityId: number;
  targetTable: string | null;
  columnName: string | null;
  characteristicName: string | null;
  currentValue: string | null;
  proposedValue: string | null;
  violationDescription: string | null;
  note: string | null;
  className: string | null;
  classCode: string | null;
  profitCenterName: string | null;
}

export interface TestRuleResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  /** The TEST run (text: bigint). */
  runId: string | null;
  /** SUCCEEDED or FAILED (the rule's test, not the call). */
  testStatus: string | null;
  rowCount: number | null;
  durationMs: number | null;
  /** Why the test failed: the SQL, the tokens, the columns, or the checks (DA-14, fixtures). */
  testMessage: string | null;
  rows: RuleFindingRow[];
}

/** A finding with its would-be outcome (written out in full: the type generator lists inherited fields last). */
export interface PreviewRow {
  entityType: string;
  atlasEntityId: number;
  targetTable: string | null;
  columnName: string | null;
  characteristicName: string | null;
  currentValue: string | null;
  proposedValue: string | null;
  violationDescription: string | null;
  note: string | null;
  className: string | null;
  classCode: string | null;
  profitCenterName: string | null;
  targetCode: string | null;
  /** CREATED, NEEDS_VALUE_CREATED, DUPLICATE_SUPPRESSED, REJECTION_MEMORY, BLOCKED_INCOMPATIBLE, INVALID_TARGET, ERROR,
   *  REPORT_ONLY or NOT_CHECKED. */
  wouldBe: string | null;
  /** The open request it would duplicate or be blocked by. */
  requestRef: string | null;
  message: string | null;
}

export interface PreviewRuleResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  ruleId: string | null;
  ruleVersion: number | null;
  requestMode: string | null;
  rowCount: number;
  checked: number;
  wouldCreate: number;
  wouldNeedValue: number;
  duplicates: number;
  rejectedBefore: number;
  blocked: number;
  cannotRequest: number;
  errors: number;
  /** The preview itself could not run the rule (its SQL fails). */
  previewError: string | null;
  rows: PreviewRow[];
}

export interface PublishRuleResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  /** PUBLISHED or ALREADY_PUBLISHED. */
  outcome: string | null;
}

export interface RetireRuleResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  ruleVersion: number | null;
}

export interface RunRulesNowResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  /** Text: bigint. Null = no rule in force, nothing ran. */
  runId: string | null;
  rulesRun: number;
  rulesFailed: number;
  results: number;
  requestsCreated: number;
  requestsSuppressed: number;
}

export interface ValidationFinding {
  ruleId: string;
  ruleVersion: number | null;
  ruleName: string | null;
  /** ERROR or WARN: advisory either way (D-38). */
  severity: string | null;
  entityType: string | null;
  atlasEntityId: number | null;
  targetTable: string | null;
  columnName: string | null;
  characteristicName: string | null;
  currentValue: string | null;
  proposedValue: string | null;
  violationDescription: string | null;
}

export interface ValidateChangesResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  findings: ValidationFinding[];
}

// ---------------------------------------------------------------------------
// Input checks (types and sizes only; the procedures hold every rule)
// ---------------------------------------------------------------------------

export const ENTITY_TYPES = ['EQUIPMENT', 'FLOC'] as const;
export const SEVERITIES = ['ERROR', 'WARN'] as const;
export const REQUEST_MODES = ['CREATE_REQUEST', 'REPORT_ONLY'] as const;
export const MAX_QUERY = 8000;
/** What a test fixture expects (rules.rule_fixture.expected_outcome, DA-57). */
export const FIXTURE_OUTCOMES = ['VIOLATES', 'PASSES'] as const;
const GROUP = /^[A-Za-z0-9_.\- ]{1,64}$/;
const CLASS = /^(\*|[A-Za-z0-9_.\-/ ]{1,20})$/;

export function checkRuleIdInput(value: unknown): string {
  const id = text('The rule id', value, 64, true);
  if (!RULE_ID.test(id)) throw new InputError('The rule id may hold letters, digits, _ . and - only.');
  return id.toUpperCase();
}

export function checkVersion(value: unknown): number {
  return whole('The rule version', value, 1, 1_000_000);
}

function jsonArray(label: string, value: string): unknown[] {
  let parsed: unknown;
  try {
    parsed = JSON.parse(value);
  } catch {
    throw new InputError(`${label} must be valid JSON.`);
  }
  if (!Array.isArray(parsed)) throw new InputError(`${label} must be a JSON list.`);
  return parsed;
}

export interface DraftInput {
  isNew: number;
  ruleId: string;
  ruleName: string;
  description: string;
  entityType: string;
  severity: string;
  requestMode: string;
  queryText: string;
  ownerGroup: string;
  resolutionGroup: string;
  classesJson: string;
  changeReason: string;
  fixturesJson: string;
}

export interface CheckedDraft {
  isNew: boolean;
  ruleId: string;
  ruleName: string;
  description: string;
  entityType: string;
  severity: string;
  requestMode: string;
  queryText: string;
  ownerGroup: string;
  resolutionGroup: string | null;
  classesJson: string;
  changeReason: string;
  fixturesJson: string | null;
}

export function checkDraft(input: DraftInput): CheckedDraft {
  const isNew = whole('isNew', input.isNew, 0, 1) === 1;
  const ownerGroup = text('The owner group', input.ownerGroup, 64, true);
  if (!GROUP.test(ownerGroup)) throw new InputError('The owner group is not a group name.');
  const resolutionGroup = orNull(text('The resolution group', input.resolutionGroup ?? '', 64));
  if (resolutionGroup !== null && !GROUP.test(resolutionGroup)) throw new InputError('The resolution group is not a group name.');
  const classes = jsonArray('The classes', text('The classes', input.classesJson, 4000, true));
  if (classes.length === 0 || classes.length > 50 || !classes.every((c) => typeof c === 'string' && CLASS.test(c.trim()))) {
    throw new InputError('Name 1 to 50 classes (codes of up to 20 characters), or * for every class.');
  }
  // The data engineer's rules.rule_fixture shape (DA-57): {entity_type, atlas_entity_id, expected_outcome, note}.
  const fixturesText = text('The test fixtures', input.fixturesJson ?? '', 4000);
  if (fixturesText !== '') {
    const fixtures = jsonArray('The test fixtures', fixturesText);
    const fine = fixtures.every((f) => {
      if (typeof f !== 'object' || f === null) return false;
      const x = f as { entity_type?: unknown; atlas_entity_id?: unknown; expected_outcome?: unknown; note?: unknown };
      return (
        (x.entity_type === undefined || ENTITY_TYPES.includes(String(x.entity_type).toUpperCase() as (typeof ENTITY_TYPES)[number])) &&
        Number.isInteger(x.atlas_entity_id) &&
        FIXTURE_OUTCOMES.includes(String(x.expected_outcome).toUpperCase() as (typeof FIXTURE_OUTCOMES)[number]) &&
        (x.note === undefined || x.note === null || (typeof x.note === 'string' && x.note.length <= 200))
      );
    });
    if (!fine || fixtures.length > 50) throw new InputError('Each fixture needs an ATLAS id and VIOLATES or PASSES; at most 50.');
  }
  return {
    isNew,
    ruleId: checkRuleIdInput(input.ruleId),
    ruleName: text('The rule name', input.ruleName, 200, true),
    description: text('The description', input.description ?? '', 2000),
    entityType: word('The object type', input.entityType, ENTITY_TYPES),
    severity: word('The severity', input.severity, SEVERITIES),
    requestMode: word('The routing mode', input.requestMode, REQUEST_MODES),
    queryText: text('The query', input.queryText, MAX_QUERY, true),
    ownerGroup,
    resolutionGroup,
    classesJson: JSON.stringify(classes.map((c) => String(c).trim().toUpperCase())),
    changeReason: text('The reason for the change', input.changeReason, 400, true),
    fixturesJson: fixturesText === '' ? null : fixturesText,
  };
}

/** The changes the submit dialog checks: 1 to 50 objects {entity_type, atlas_entity_id, target_table, ...}. */
export function checkChanges(value: unknown): string {
  const raw = text('The changes', value, 40_000, true);
  const list = jsonArray('The changes', raw);
  if (list.length === 0 || list.length > 50) throw new InputError('Send 1 to 50 changes.');
  if (!list.every((c) => typeof c === 'object' && c !== null && Number.isInteger((c as { atlas_entity_id?: unknown }).atlas_entity_id))) {
    throw new InputError('Each change names an object by its ATLAS id.');
  }
  return raw;
}

// ---------------------------------------------------------------------------
// Row readers
// ---------------------------------------------------------------------------

const count = (v: unknown): number => num(v) ?? 0;
const idText = (v: unknown): string | null => (v === null || v === undefined ? null : typeof v === 'bigint' ? v.toString() : String(v));

function findingRow(r: Row): RuleFindingRow {
  return {
    entityType: str(r['entity_type']) ?? '',
    atlasEntityId: num(r['atlas_entity_id']) ?? 0,
    targetTable: str(r['target_table']),
    columnName: str(r['column_name']),
    characteristicName: str(r['characteristic_name']),
    currentValue: str(r['current_value']),
    proposedValue: str(r['proposed_value']),
    violationDescription: str(r['violation_description']),
    note: str(r['note']),
    className: str(r['class_name']),
    classCode: str(r['class_code']),
    profitCenterName: str(r['profit_center_name']),
  };
}

function previewRow(r: Row): PreviewRow {
  return {
    ...findingRow(r),
    targetCode: str(r['target_code']),
    wouldBe: str(r['would_be']),
    requestRef: str(r['request_ref']),
    message: str(r['message']),
  };
}

function validationRow(r: Row): ValidationFinding {
  return {
    ruleId: str(r['rule_id']) ?? '',
    ruleVersion: num(r['rule_version']),
    ruleName: str(r['rule_name']),
    severity: str(r['severity']),
    entityType: str(r['entity_type']),
    atlasEntityId: num(r['atlas_entity_id']),
    targetTable: str(r['target_table']),
    columnName: str(r['column_name']),
    characteristicName: str(r['characteristic_name']),
    currentValue: str(r['current_value']),
    proposedValue: str(r['proposed_value']),
    violationDescription: str(r['violation_description']),
  };
}

/** Exposed for the unit test. */
export const EDITOR_READERS = { findingRow, previewRow, validationRow } as const;

const sets = (r: { recordsets?: unknown }): Row[][] => (r.recordsets ?? []) as Row[][];

// ---------------------------------------------------------------------------
// The functions
// ---------------------------------------------------------------------------

const EMPTY_SAVE = { ruleId: null, ruleVersion: null, ruleStatus: null };

export async function runSaveRuleDraft(input: DraftInput, accessToken: string | null | undefined, getSqlToken: () => string): Promise<SaveRuleDraftResult> {
  const started = performance.now();
  let d: CheckedDraft;
  try {
    d = checkDraft(input);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_SAVE });
  }
  return act('saveRuleDraft', 'save the rule', accessToken, getSqlToken, { ...EMPTY_SAVE } as Omit<SaveRuleDraftResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('is_new', sql.Bit, d.isNew)
      .input('rule_id', sql.NVarChar(64), d.ruleId)
      .input('rule_name', sql.NVarChar(200), d.ruleName)
      .input('description', sql.NVarChar(2000), d.description)
      .input('entity_type', sql.NVarChar(10), d.entityType)
      .input('severity', sql.NVarChar(5), d.severity)
      .input('request_mode', sql.NVarChar(14), d.requestMode)
      .input('query_text', sql.NVarChar(sql.MAX), d.queryText)
      .input('owner_group', sql.NVarChar(64), d.ownerGroup)
      .input('resolution_group', sql.NVarChar(64), d.resolutionGroup)
      .input('classes_json', sql.NVarChar(4000), d.classesJson)
      .input('change_reason', sql.NVarChar(400), d.changeReason)
      .input('fixtures_json', sql.NVarChar(4000), d.fixturesJson)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_rule_save_draft');
    const row = r.recordset?.[0];
    return { ruleId: str(row?.['rule_id']), ruleVersion: num(row?.['rule_version']), ruleStatus: str(row?.['status']) };
  });
}

const EMPTY_TEST = { runId: null, testStatus: null, rowCount: null, durationMs: null, testMessage: null, rows: [] as RuleFindingRow[] };

export async function runTestRule(
  ruleId: string,
  ruleVersion: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<TestRuleResult> {
  const started = performance.now();
  let id: string;
  let ver: number;
  try {
    id = checkRuleIdInput(ruleId);
    ver = checkVersion(ruleVersion);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_TEST });
  }
  return act('testRule', 'test the rule', accessToken, getSqlToken, { ...EMPTY_TEST } as Omit<TestRuleResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('rule_id', sql.NVarChar(64), id)
      .input('rule_version', sql.Int, ver)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_rule_test');
    const all = sets(r);
    const head = all[0]?.[0];
    const rows = (all[1] ?? []).map(findingRow);
    console.log(`testRule: ${str(head?.['status']) ?? 'no status'} rows=${num(head?.['row_count']) ?? 0}`);
    return {
      runId: idText(head?.['run_id']),
      testStatus: str(head?.['status']),
      rowCount: num(head?.['row_count']),
      durationMs: num(head?.['duration_ms']),
      testMessage: str(head?.['error_message']),
      rows,
    };
  });
}

const EMPTY_PREVIEW = {
  ruleId: null,
  ruleVersion: null,
  requestMode: null,
  rowCount: 0,
  checked: 0,
  wouldCreate: 0,
  wouldNeedValue: 0,
  duplicates: 0,
  rejectedBefore: 0,
  blocked: 0,
  cannotRequest: 0,
  errors: 0,
  previewError: null,
  rows: [] as PreviewRow[],
};

export async function runPreviewRule(
  ruleId: string,
  ruleVersion: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<PreviewRuleResult> {
  const started = performance.now();
  let id: string;
  let ver: number;
  try {
    id = checkRuleIdInput(ruleId);
    ver = checkVersion(ruleVersion);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_PREVIEW });
  }
  return act('previewRule', 'preview the rule', accessToken, getSqlToken, { ...EMPTY_PREVIEW } as Omit<PreviewRuleResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('rule_id', sql.NVarChar(64), id)
      .input('rule_version', sql.Int, ver)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_rule_preview');
    const all = sets(r);
    const h = all[0]?.[0];
    const rows = (all[1] ?? []).map(previewRow);
    console.log(`previewRule: rows=${rows.length}`);
    return {
      ruleId: str(h?.['rule_id']),
      ruleVersion: num(h?.['rule_version']),
      requestMode: str(h?.['request_mode']),
      rowCount: count(h?.['row_count']),
      checked: count(h?.['checked']),
      wouldCreate: count(h?.['would_create']),
      wouldNeedValue: count(h?.['would_need_value']),
      duplicates: count(h?.['duplicates']),
      rejectedBefore: count(h?.['rejected_before']),
      blocked: count(h?.['blocked']),
      cannotRequest: count(h?.['cannot_request']),
      errors: count(h?.['errors']),
      previewError: str(h?.['error_message']),
      rows,
    };
  });
}

const EMPTY_PUBLISH = { outcome: null };

export async function runPublishRule(
  ruleId: string,
  ruleVersion: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<PublishRuleResult> {
  const started = performance.now();
  let id: string;
  let ver: number;
  try {
    id = checkRuleIdInput(ruleId);
    ver = checkVersion(ruleVersion);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_PUBLISH });
  }
  return act('publishRule', 'publish the rule', accessToken, getSqlToken, { ...EMPTY_PUBLISH } as Omit<PublishRuleResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('rule_id', sql.NVarChar(64), id)
      .input('rule_version', sql.Int, ver)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_rule_publish');
    return { outcome: str(r.recordset?.[0]?.['outcome']) };
  });
}

const EMPTY_RETIRE = { ruleVersion: null };

export async function runRetireRule(
  ruleId: string,
  changeReason: string,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<RetireRuleResult> {
  const started = performance.now();
  let id: string;
  let why: string;
  try {
    id = checkRuleIdInput(ruleId);
    why = text('The reason', changeReason, 400, true);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_RETIRE });
  }
  return act('retireRule', 'retire the rule', accessToken, getSqlToken, { ...EMPTY_RETIRE } as Omit<RetireRuleResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('rule_id', sql.NVarChar(64), id)
      .input('change_reason', sql.NVarChar(400), why)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_rule_retire');
    return { ruleVersion: num(r.recordset?.[0]?.['rule_version']) };
  });
}

const EMPTY_RUN = { runId: null, rulesRun: 0, rulesFailed: 0, results: 0, requestsCreated: 0, requestsSuppressed: 0 };

/** ruleId '' = every rule in force. */
export async function runRulesNow(ruleId: string, accessToken: string | null | undefined, getSqlToken: () => string): Promise<RunRulesNowResult> {
  const started = performance.now();
  let id: string | null;
  try {
    const raw = text('The rule id', ruleId ?? '', 64);
    id = raw === '' ? null : checkRuleIdInput(raw);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_RUN });
  }
  return act('runRulesNow', 'run the rules', accessToken, getSqlToken, { ...EMPTY_RUN } as Omit<RunRulesNowResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('rule_id', sql.NVarChar(64), id)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_rules_run_now');
    const row = r.recordset?.[0];
    console.log(`runRulesNow: rules=${count(row?.['rules_run'])} created=${count(row?.['requests_created'])}`);
    return {
      runId: idText(row?.['run_id']),
      rulesRun: count(row?.['rules_run']),
      rulesFailed: count(row?.['rules_failed']),
      results: count(row?.['results']),
      requestsCreated: count(row?.['requests_created']),
      requestsSuppressed: count(row?.['requests_suppressed']),
    };
  });
}

const EMPTY_VALIDATE = { findings: [] as ValidationFinding[] };

export async function runValidateChanges(
  changesJson: string,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<ValidateChangesResult> {
  const started = performance.now();
  let changes: string;
  try {
    changes = checkChanges(changesJson);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_VALIDATE });
  }
  return act('validateChanges', 'check the changes against the rules', accessToken, getSqlToken, { ...EMPTY_VALIDATE } as Omit<ValidateChangesResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('changes_json', sql.NVarChar(sql.MAX), changes)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_request_validate');
    const findings = (r.recordset ?? []).map(validationRow);
    console.log(`validateChanges: findings=${findings.length}`);
    return { findings };
  });
}
