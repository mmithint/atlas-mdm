/**
 * The request write path's functions (APP-3; MIG-3 on the version-2 contract, FINAL_PLAN_2.0/03 sections 4.2 to 4.4, 6.3).
 *
 *   createChangeRequest  -> app.usp_request_create          (an ATLAS id and a target code from getRequestFormOptions)
 *   decideRequest        -> app.usp_request_decide, then, after a final approval, app.usp_request_apply_approved
 *   bulkApprove          -> app.usp_request_bulk_decide, then app.usp_request_apply_approved_batch (time budget)
 *   resubmitRequest      -> app.usp_request_resubmit          (also "provide a value" for a NEEDS_VALUE request)
 *   cancelRequest        -> app.usp_request_cancel
 *   getRequestChecks     -> app.usp_request_checks            (a read)
 *   getRequestEvidence   -> app.usp_request_evidence          (a read)
 *
 * Functions are thin (D-03): they check their inputs, find out who is calling (the verified token, never the browser's
 * word), run ONE business procedure and hand the answer back. The apply after a final approval is the one accepted
 * second call (03 section 4.4): the approval commits first and is never undone by the apply; the apply's failure is
 * reported in `apply`, not thrown.
 *
 * Names and counts only in the log: an e-mail address, a value or a reason can be client data.
 */
import sql from 'mssql';
import type { ConnectionPool } from 'mssql';

import { describeSqlError } from './sql.js';
import {
  InputError,
  act,
  invalid,
  num,
  on,
  orNull,
  requestIdOf,
  str,
  text,
  whole,
  word,
  type Envelope,
  type Row,
  type Timing,
} from './runner.js';

// ---------------------------------------------------------------------------
// The answers (flat on purpose: the generated contract in types.ts is compared with them)
// ---------------------------------------------------------------------------

/** What applying the approved change in gold answered (app.usp_request_apply_approved). */
export interface ApplyResult {
  /** APPLIED, ALREADY_APPLIED, STALE, NOT_ELIGIBLE, ERROR, DEFERRED (bulk: the time budget was spent), or SKIPPED. */
  outcome: string;
  /** Gold's sync status: PendingSAP, AtlasOnly, Stale, ...; null when gold did not answer. */
  syncStatus: string | null;
  /** The request's status afterwards: APPLIED, ATLAS_ONLY, STALE, or still APPROVED. */
  newStatus: string | null;
  buildRunId: number | null;
  message: string | null;
}

export interface CreateRequestResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  requestId: number | null;
  requestRef: string | null;
  /** CREATED, DUPLICATE_SUPPRESSED (the request that already proposes it is returned) or BLOCKED_INCOMPATIBLE. */
  outcome: string | null;
  responsibleGroup: string | null;
  accountableGroup: string | null;
}

export interface DecideRequestResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  requestId: number | null;
  requestRef: string | null;
  decision: string | null;
  previousStatus: string | null;
  newStatus: string | null;
  stage: string | null;
  /** True when this was the final approval: app.approved_change was written and the apply was attempted (`apply`). */
  needsApply: boolean;
  apply: ApplyResult | null;
}

export interface BulkRow {
  requestId: number | null;
  requestRef: string | null;
  /** DECIDED or SKIPPED. */
  outcome: string;
  newStatus: string | null;
  /** Why it was skipped (the refusal text of the decision procedure); null when decided. */
  reason: string | null;
  apply: ApplyResult | null;
}

export interface BulkApproveResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  decided: number;
  skipped: number;
  results: BulkRow[];
}

export interface ResubmitRequestResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  requestId: number | null;
  requestRef: string | null;
  newStatus: string | null;
  newValue: string | null;
}

export interface CancelRequestResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  requestId: number | null;
  requestRef: string | null;
  previousStatus: string | null;
  newStatus: string | null;
}

export interface CheckRow {
  order: number;
  code: string;
  /** PASS, FAIL or NOT_CHECKED. */
  checkStatus: string;
  message: string;
  checkedAtUtc: string | null;
}

export interface RequestChecksResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  requestStatus: string | null;
  checks: CheckRow[];
}

export interface RequestEvidenceResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  requestRef: string | null;
  createdAtUtc: string | null;
  createdBy: string | null;
  /** The evidence snapshot as JSON text (what the requester or the rule saw), null when there is none. */
  detailsJson: string | null;
}

// ---------------------------------------------------------------------------
// Input checks (types, sizes, words; never business rules)
// ---------------------------------------------------------------------------

const MAX_BULK = 100;
/** ATLAS ids: int; negative ids are the dev mirror's synthetic rows (D-32), so they are valid. */
export const ATLAS_ID_MIN = -2_147_483_648;
export const ATLAS_ID_MAX = 2_147_483_647;
/** F:<field>, H:<table>.<column>, C:<class|*>:<characteristic>, K:<class> (03 section 4.2). The procedure checks the list. */
export const TARGET_CODE = /^[FHCK]:[A-Za-z0-9_.*:+ -]{1,197}$/;

export interface CreateRequestInput {
  /** MANUAL (desktop) or FIELD (field view). Rule and import requests are made by the system, never from the browser. */
  source: string;
  entityType: string;
  /** The ATLAS id of the equipment or FLOC (atlas_equipment_id / atlas_floc_id). */
  atlasEntityId: number;
  /** A target code from getRequestFormOptions. */
  targetCode: string;
  /** The value the person saw; empty = the current golden value (the procedure reads it). */
  oldValue: string;
  newValue: string;
  reason: string;
  comment: string;
  /** JSON text, empty for none. The procedure checks that it is JSON. */
  evidenceJson: string;
}

interface CheckedCreate {
  source: string;
  entityType: string;
  atlasEntityId: number;
  targetCode: string;
  oldValue: string | null;
  newValue: string;
  reason: string;
  comment: string | null;
  evidenceJson: string | null;
}

export function checkCreate(input: CreateRequestInput): CheckedCreate {
  const source = word('The source', input.source, ['MANUAL', 'FIELD']);
  const entityType = word('The entity type', input.entityType, ['EQUIPMENT', 'FLOC']);
  const atlasEntityId = whole('The ATLAS id', input.atlasEntityId, ATLAS_ID_MIN, ATLAS_ID_MAX);
  const targetCode = text('The target', input.targetCode, 200, true);
  if (!TARGET_CODE.test(targetCode)) throw new InputError('The target is not a target code.');
  return {
    source,
    entityType,
    atlasEntityId,
    targetCode,
    oldValue: orNull(text('The old value', input.oldValue, 400)),
    newValue: text('The new value', input.newValue, 400, true),
    reason: text('The reason', input.reason, 400, true),
    comment: orNull(text('The comment', input.comment, 1000)),
    evidenceJson: orNull(text('The evidence', input.evidenceJson, 4000)),
  };
}

// ---------------------------------------------------------------------------
// The apply in gold, after a final approval (03 section 4.4)
// ---------------------------------------------------------------------------

/**
 * Applies ONE approved request in gold (the stand-in until gate G2) through app.usp_request_apply_approved, which maps
 * the answer to the request's status. Never throws: the approval has already committed, so a failure is reported.
 */
export async function applyAfterApproval(pool: ConnectionPool, requestId: number, actor: string): Promise<ApplyResult> {
  try {
    const r = await pool
      .request()
      .input('request_id', sql.BigInt, String(requestId))
      .input('actor', sql.NVarChar(256), actor)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_request_apply_approved');
    const row = r.recordset?.[0];
    return {
      outcome: str(row?.['outcome']) ?? 'ERROR',
      syncStatus: str(row?.['sync_status']),
      newStatus: str(row?.['new_status']),
      buildRunId: num(row?.['build_run_id']),
      message: str(row?.['message']),
    };
  } catch (err) {
    const info = describeSqlError(err);
    console.error(`apply after approval failed: ${info.number ?? 'no number'}`);
    return {
      outcome: 'ERROR',
      syncStatus: null,
      newStatus: 'APPROVED',
      buildRunId: null,
      message: `The change was approved but could not be applied in gold (${info.number ?? 'no error number'}): ${info.message}`,
    };
  }
}

// ---------------------------------------------------------------------------
// createChangeRequest
// ---------------------------------------------------------------------------

const EMPTY_CREATE = {
  requestId: null,
  requestRef: null,
  outcome: null,
  responsibleGroup: null,
  accountableGroup: null,
} as const;

export async function runCreateRequest(
  input: CreateRequestInput,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<CreateRequestResult> {
  const started = performance.now();
  let c: CheckedCreate;
  try {
    c = checkCreate(input);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_CREATE });
  }
  return act('createChangeRequest', 'create the request', accessToken, getSqlToken, { ...EMPTY_CREATE } as Omit<CreateRequestResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('source_type', sql.NVarChar(20), c.source)
      .input('entity_type', sql.NVarChar(10), c.entityType)
      .input('atlas_entity_id', sql.Int, c.atlasEntityId)
      .input('target_code', sql.NVarChar(200), c.targetCode)
      .input('reason', sql.NVarChar(400), c.reason)
      .input('requested_by', sql.NVarChar(256), email)
      .input('old_value', sql.NVarChar(400), c.oldValue)
      .input('new_value', sql.NVarChar(400), c.newValue)
      .input('comment', sql.NVarChar(1000), c.comment)
      .input('evidence_json', sql.NVarChar(4000), c.evidenceJson)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_request_create');
    const row = r.recordset?.[0];
    return {
      requestId: num(row?.['request_id']),
      requestRef: str(row?.['request_ref']),
      outcome: str(row?.['outcome']),
      responsibleGroup: str(row?.['responsible_group']),
      accountableGroup: str(row?.['accountable_group']),
    };
  });
}

// ---------------------------------------------------------------------------
// decideRequest
// ---------------------------------------------------------------------------

const EMPTY_DECIDE = {
  requestId: null,
  requestRef: null,
  decision: null,
  previousStatus: null,
  newStatus: null,
  stage: null,
  needsApply: false,
  apply: null,
} as const;

export interface DecideInput {
  requestId: number;
  /** APPROVE, REJECT or RETURN. */
  decision: string;
  /** Required by the procedure for REJECT and RETURN. */
  comment: string;
  /** The status the screen showed; the procedure refuses when the request has moved on. Empty = do not check. */
  expectedStatus: string;
  /** RETURN only: the e-mail of the person to return it to (one of the detail's `returnCandidates`). Empty = the default. */
  returnTo: string;
}

export async function runDecideRequest(
  input: DecideInput,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<DecideRequestResult> {
  const started = performance.now();
  let id: number, decision: string, comment: string | null, expected: string | null, returnTo: string | null;
  try {
    id = requestIdOf(input.requestId);
    decision = word('The decision', input.decision, ['APPROVE', 'REJECT', 'RETURN']);
    comment = orNull(text('The comment', input.comment, 1000));
    expected = orNull(text('The expected status', input.expectedStatus, 24));
    returnTo = orNull(text('The return recipient', input.returnTo ?? '', 256));
    if (returnTo !== null && decision !== 'RETURN') throw new InputError('A return recipient only goes with RETURN.');
    if (returnTo !== null && !/^[^@\s]+@[^@\s]+$/.test(returnTo)) throw new InputError('The return recipient is not an e-mail address.');
  } catch (err) {
    return invalid(err, started, { ...EMPTY_DECIDE });
  }
  return act('decideRequest', 'record the decision', accessToken, getSqlToken, { ...EMPTY_DECIDE } as Omit<DecideRequestResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('request_id', sql.BigInt, String(id))
      .input('actor_email', sql.NVarChar(256), email)
      .input('decision', sql.NVarChar(10), decision)
      .input('comment', sql.NVarChar(1000), comment)
      .input('expected_status', sql.NVarChar(24), expected)
      .input('return_recipient_type', sql.NVarChar(10), returnTo === null ? null : 'USER')
      .input('return_recipient', sql.NVarChar(256), returnTo)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_request_decide');
    const row = r.recordset?.[0];
    const needsApply = on(row?.['needs_apply']);
    // The decision has committed (with app.approved_change). Only now is the change applied in gold.
    const apply = needsApply ? await applyAfterApproval(pool, id, email) : null;
    return {
      requestId: num(row?.['request_id']),
      requestRef: str(row?.['request_ref']),
      decision: str(row?.['decision']),
      previousStatus: str(row?.['previous_status']),
      newStatus: apply?.newStatus ?? str(row?.['new_status']),
      stage: str(row?.['stage']),
      needsApply,
      apply,
    };
  });
}

// ---------------------------------------------------------------------------
// bulkApprove
// ---------------------------------------------------------------------------

const EMPTY_BULK = { decided: 0, skipped: 0, results: [] as BulkRow[] };

export interface BulkInput {
  /** Request numbers separated by commas, at most 100. */
  requestIds: string;
  comment: string;
}

export function checkBulkIds(value: unknown): number[] {
  const list = text('The request numbers', value, 4000, true);
  const parts = list.split(',').map((p) => p.trim()).filter((p) => p !== '');
  if (parts.length === 0) throw new InputError('Name at least one request.');
  if (parts.length > MAX_BULK) throw new InputError(`At most ${MAX_BULK} requests can be approved at once.`);
  const ids = parts.map((p) => {
    if (!/^[0-9]{1,15}$/.test(p)) throw new InputError(`"${p.slice(0, 20)}" is not a request number.`);
    return Number(p);
  });
  return [...new Set(ids)];
}

export async function runBulkApprove(
  input: BulkInput,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<BulkApproveResult> {
  const started = performance.now();
  let ids: number[], comment: string | null;
  try {
    ids = checkBulkIds(input.requestIds);
    comment = orNull(text('The comment', input.comment, 1000));
  } catch (err) {
    return invalid(err, started, { ...EMPTY_BULK, results: [] });
  }
  return act('bulkApprove', 'approve the requests', accessToken, getSqlToken, { ...EMPTY_BULK, results: [] as BulkRow[] } as Omit<BulkApproveResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('request_ids', sql.NVarChar(4000), ids.join(','))
      .input('actor_email', sql.NVarChar(256), email)
      .input('decision', sql.NVarChar(10), 'APPROVE')
      .input('comment', sql.NVarChar(1000), comment)
      .execute<Row>('app.usp_request_bulk_decide');

    const results: BulkRow[] = [];
    for (const row of r.recordset ?? []) {
      const decided = str(row['outcome']) === 'DECIDED';
      results.push({
        requestId: num(row['request_id']),
        requestRef: str(row['request_ref']),
        outcome: decided ? 'DECIDED' : 'SKIPPED',
        newStatus: str(row['new_status']),
        reason: str(row['reason']),
        apply: null,
      });
    }

    // The final approvals have committed. Apply them in one batch call within the time budget (the rest: DEFERRED,
    // applied by the nightly build). A failure of the batch call is reported on every row, never thrown.
    const toApply = (r.recordset ?? []).filter((row) => str(row['outcome']) === 'DECIDED' && on(row['needs_apply'])).map((row) => num(row['request_id']));
    if (toApply.length > 0) {
      try {
        const b = await pool
          .request()
          .input('request_ids', sql.NVarChar(4000), toApply.join(','))
          .input('actor', sql.NVarChar(256), email)
          .execute<Row>('app.usp_request_apply_approved_batch');
        for (const a of b.recordset ?? []) {
          const target = results.find((x) => x.requestId === num(a['request_id']));
          if (!target) continue;
          target.apply = {
            outcome: str(a['outcome']) ?? 'ERROR',
            syncStatus: str(a['sync_status']),
            newStatus: str(a['new_status']),
            buildRunId: num(a['build_run_id']),
            message: str(a['message']),
          };
          target.newStatus = target.apply.newStatus ?? target.newStatus;
        }
      } catch (err) {
        const info = describeSqlError(err);
        console.error(`bulk apply failed: ${info.number ?? 'no number'}`);
        for (const x of results) {
          if (toApply.includes(x.requestId)) {
            x.apply = { outcome: 'ERROR', syncStatus: null, newStatus: 'APPROVED', buildRunId: null,
              message: `Approved, but the apply in gold could not be called (${info.number ?? 'no error number'}): ${info.message}` };
          }
        }
      }
    }
    const decidedCount = results.filter((x) => x.outcome === 'DECIDED').length;
    return { decided: decidedCount, skipped: results.length - decidedCount, results };
  });
}

// ---------------------------------------------------------------------------
// resubmitRequest, cancelRequest
// ---------------------------------------------------------------------------

const EMPTY_RESUBMIT = { requestId: null, requestRef: null, newStatus: null, newValue: null } as const;

export interface ResubmitInput {
  requestId: number;
  /** A corrected proposed value; empty keeps the current one. */
  newValue: string;
  comment: string;
  /** A corrected reason (REQ-07, MIG-9); empty keeps the request's reason. */
  reason?: string;
}

export async function runResubmitRequest(
  input: ResubmitInput,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<ResubmitRequestResult> {
  const started = performance.now();
  let id: number, newValue: string | null, comment: string | null, reason: string | null;
  try {
    id = requestIdOf(input.requestId);
    newValue = orNull(text('The corrected value', input.newValue, 400));
    comment = orNull(text('The comment', input.comment, 1000));
    reason = orNull(text('The reason', input.reason ?? '', 400));
  } catch (err) {
    return invalid(err, started, { ...EMPTY_RESUBMIT });
  }
  return act('resubmitRequest', 'resubmit the request', accessToken, getSqlToken, { ...EMPTY_RESUBMIT } as Omit<ResubmitRequestResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('request_id', sql.BigInt, String(id))
      .input('actor_email', sql.NVarChar(256), email)
      .input('new_value', sql.NVarChar(400), newValue)
      .input('comment', sql.NVarChar(1000), comment)
      .input('reason', sql.NVarChar(400), reason)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_request_resubmit');
    const row = r.recordset?.[0];
    return {
      requestId: num(row?.['request_id']),
      requestRef: str(row?.['request_ref']),
      newStatus: str(row?.['new_status']),
      newValue: str(row?.['new_value']),
    };
  });
}

const EMPTY_CANCEL = { requestId: null, requestRef: null, previousStatus: null, newStatus: null } as const;

export interface CancelInput {
  requestId: number;
  comment: string;
}

export async function runCancelRequest(
  input: CancelInput,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<CancelRequestResult> {
  const started = performance.now();
  let id: number, comment: string | null;
  try {
    id = requestIdOf(input.requestId);
    comment = orNull(text('The comment', input.comment, 1000));
  } catch (err) {
    return invalid(err, started, { ...EMPTY_CANCEL });
  }
  return act('cancelRequest', 'withdraw the request', accessToken, getSqlToken, { ...EMPTY_CANCEL } as Omit<CancelRequestResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('request_id', sql.BigInt, String(id))
      .input('actor_email', sql.NVarChar(256), email)
      .input('comment', sql.NVarChar(1000), comment)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_request_cancel');
    const row = r.recordset?.[0];
    return {
      requestId: num(row?.['request_id']),
      requestRef: str(row?.['request_ref']),
      previousStatus: str(row?.['previous_status']),
      newStatus: str(row?.['new_status']),
    };
  });
}

// ---------------------------------------------------------------------------
// getRequestChecks, getRequestEvidence (reads)
// ---------------------------------------------------------------------------

const EMPTY_CHECKS = { requestStatus: null, checks: [] as CheckRow[] };

export async function runRequestChecks(
  requestId: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<RequestChecksResult> {
  const started = performance.now();
  let id: number;
  try {
    id = requestIdOf(requestId);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_CHECKS, checks: [] });
  }
  return act('getRequestChecks', 'read the checks', accessToken, getSqlToken, { ...EMPTY_CHECKS, checks: [] as CheckRow[] } as Omit<RequestChecksResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('request_id', sql.BigInt, String(id))
      .input('actor_email', sql.NVarChar(256), email)
      .execute<Row>('app.usp_request_checks');
    const rows = r.recordset ?? [];
    return {
      requestStatus: str(rows[0]?.['request_status']),
      checks: rows.map((row) => ({
        order: num(row['check_order']) ?? 0,
        code: str(row['check_code']) ?? '',
        checkStatus: str(row['check_status']) ?? 'NOT_CHECKED',
        message: str(row['message']) ?? '',
        checkedAtUtc: str(row['checked_at_utc']),
      })),
    };
  });
}

const EMPTY_EVIDENCE = { requestRef: null, createdAtUtc: null, createdBy: null, detailsJson: null } as const;

export async function runRequestEvidence(
  requestId: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<RequestEvidenceResult> {
  const started = performance.now();
  let id: number;
  try {
    id = requestIdOf(requestId);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_EVIDENCE });
  }
  return act('getRequestEvidence', 'read the evidence', accessToken, getSqlToken, { ...EMPTY_EVIDENCE } as Omit<RequestEvidenceResult, keyof Envelope>, async (pool) => {
    const r = await pool.request().input('request_id', sql.BigInt, String(id)).execute<Row>('app.usp_request_evidence');
    const row = r.recordset?.[0];
    return {
      requestRef: str(row?.['request_ref']),
      createdAtUtc: str(row?.['created_at_utc']),
      createdBy: str(row?.['created_by']),
      detailsJson: str(row?.['details_json']),
    };
  });
}
