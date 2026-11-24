/**
 * The gold-integration functions an admin uses (MIG-4; FINAL_PLAN_2.0/03 sections 4.4, 5 and 6.2).
 *
 *   refreshGoldStatus   -> app.usp_ingest_gold_events     ("Refresh SAP status": read the gold events now, as the nightly
 *                                                          pipeline does; the procedure refuses anyone but an admin)
 *   retryApply          -> app.usp_request_retry_apply    (S-3 "Retry apply": an APPROVED request whose apply failed or
 *                                                          was deferred; admin check, then app.usp_request_apply_approved)
 *   getGoldStatus       -> app.usp_gold_status            (watermarks, last build runs, which copy of gold the views read)
 *   simulateGoldEvent   -> app.usp_gold_simulate_event    (SPIKE: the "Simulate SAP event" card; mirror only. Removed with
 *                                                          the card in MIG-6: D-54 / D-55 keep it through the readout)
 *
 * Thin, like every function (D-03): check the inputs, find out who is calling from the verified token, run ONE
 * procedure, hand the answer back. Every rule, including "admin only", is in the procedures.
 * Counts and codes only in the log.
 */
import sql from 'mssql';

import {
  act,
  invalid,
  num,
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
// The answers
// ---------------------------------------------------------------------------

export interface RefreshGoldStatusResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  /** GOLD (the data engineer's tables) or DEV (the dev mirror). */
  sourceKey: string | null;
  eventsRead: number;
  lastEventId: number | null;
  statusChanges: number;
  duplicates: number;
  unknownRequests: number;
}

export interface RetryApplyResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  requestId: number | null;
  /** The build's answer: APPLIED, ALREADY_APPLIED, STALE, NOT_ELIGIBLE or ERROR. */
  outcome: string | null;
  syncStatus: string | null;
  /** The request's status afterwards (still APPROVED when it failed again). */
  newStatus: string | null;
  buildRunId: number | null;
  message: string | null;
}

export interface WatermarkRow {
  sourceKey: string;
  lastEventId: number | null;
  eventsIngested: number | null;
  updatedBy: string | null;
  updatedAtUtc: string | null;
}

export interface BuildRunRow {
  buildRunId: number | null;
  mode: string | null;
  changeRequestId: number | null;
  runStatus: string | null;
  startedAtUtc: string | null;
  completedAtUtc: string | null;
  changesApplied: number | null;
  changesStale: number | null;
  errorMessage: string | null;
}

export interface GoldStatusResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  /** The copy this app uses: DEV or GOLD. */
  goldSource: string | null;
  /** GOLD_SOURCE as stored (the switch file sets it). */
  goldSourceSetting: string | null;
  l1Views: number;
  l1OnMirror: number;
  l1OnGold: number;
  pendingEvents: number;
  approvedNotApplied: number;
  lastIngestAtUtc: string | null;
  watermarks: WatermarkRow[];
  buildRuns: BuildRunRow[];
}

export interface SimulateGoldEventResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  eventId: number | null;
  buildRunId: number | null;
  eventType: string | null;
  requestId: number | null;
}

// ---------------------------------------------------------------------------
// Input checks
// ---------------------------------------------------------------------------

/** The event types the mirror can simulate (dev.usp_simulate_gold_event). */
export const SIMULATED_EVENTS = ['SUBMITTED', 'SAP_VERIFIED', 'SAP_MISMATCH', 'SAP_REJECTED', 'SAP_DATA_CHANGED'] as const;

/** 0 = the procedure's default batch (setting INGEST_BATCH_SIZE). */
export function checkMaxEvents(value: unknown): number | null {
  const n = whole('The number of events', value, 0, 100_000);
  return n === 0 ? null : n;
}

export interface SimulateInput {
  requestId: number;
  eventType: string;
  /** The value SAP now holds (SAP_MISMATCH and SAP_DATA_CHANGED); empty otherwise. */
  sapValue: string;
}

export function checkSimulate(input: SimulateInput): { requestId: number; eventType: string; sapValue: string | null } {
  return {
    requestId: requestIdOf(input.requestId),
    eventType: word('The event type', input.eventType, SIMULATED_EVENTS),
    sapValue: orNull(text('The SAP value', input.sapValue, 400)),
  };
}

// ---------------------------------------------------------------------------
// refreshGoldStatus
// ---------------------------------------------------------------------------

const EMPTY_REFRESH = {
  sourceKey: null,
  eventsRead: 0,
  lastEventId: null,
  statusChanges: 0,
  duplicates: 0,
  unknownRequests: 0,
};

export async function runRefreshGoldStatus(
  maxEvents: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<RefreshGoldStatusResult> {
  const started = performance.now();
  let max: number | null;
  try {
    max = checkMaxEvents(maxEvents);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_REFRESH });
  }
  return act('refreshGoldStatus', 'read the gold events', accessToken, getSqlToken, { ...EMPTY_REFRESH } as Omit<RefreshGoldStatusResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('actor', sql.NVarChar(256), email)
      .input('max_events', sql.Int, max)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_ingest_gold_events');
    const row = r.recordset?.[0];
    return {
      sourceKey: str(row?.['source_key']),
      eventsRead: num(row?.['events_read']) ?? 0,
      lastEventId: num(row?.['last_event_id']),
      statusChanges: num(row?.['status_changes']) ?? 0,
      duplicates: num(row?.['duplicates']) ?? 0,
      unknownRequests: num(row?.['unknown_requests']) ?? 0,
    };
  });
}

// ---------------------------------------------------------------------------
// retryApply
// ---------------------------------------------------------------------------

const EMPTY_RETRY = { requestId: null, outcome: null, syncStatus: null, newStatus: null, buildRunId: null, message: null };

export async function runRetryApply(
  requestId: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<RetryApplyResult> {
  const started = performance.now();
  let id: number;
  try {
    id = requestIdOf(requestId);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_RETRY });
  }
  return act('retryApply', 'apply the change in gold', accessToken, getSqlToken, { ...EMPTY_RETRY } as Omit<RetryApplyResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('request_id', sql.BigInt, String(id))
      .input('actor_email', sql.NVarChar(256), email)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_request_retry_apply');
    const row = r.recordset?.[0];
    return {
      requestId: num(row?.['request_id']),
      outcome: str(row?.['outcome']),
      syncStatus: str(row?.['sync_status']),
      newStatus: str(row?.['new_status']),
      buildRunId: num(row?.['build_run_id']),
      message: str(row?.['message']),
    };
  });
}

// ---------------------------------------------------------------------------
// getGoldStatus
// ---------------------------------------------------------------------------

const EMPTY_STATUS = {
  goldSource: null,
  goldSourceSetting: null,
  l1Views: 0,
  l1OnMirror: 0,
  l1OnGold: 0,
  pendingEvents: 0,
  approvedNotApplied: 0,
  lastIngestAtUtc: null,
  watermarks: [] as WatermarkRow[],
  buildRuns: [] as BuildRunRow[],
};

export async function runGoldStatus(accessToken: string | null | undefined, getSqlToken: () => string): Promise<GoldStatusResult> {
  return act('getGoldStatus', 'read the gold status', accessToken, getSqlToken, { ...EMPTY_STATUS } as Omit<GoldStatusResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_gold_status');
    const sets = (r.recordsets ?? []) as Row[][];
    const head = sets[0]?.[0];
    return {
      goldSource: str(head?.['gold_source']),
      goldSourceSetting: str(head?.['gold_source_setting']),
      l1Views: num(head?.['l1_views']) ?? 0,
      l1OnMirror: num(head?.['l1_on_mirror']) ?? 0,
      l1OnGold: num(head?.['l1_on_gold']) ?? 0,
      pendingEvents: num(head?.['pending_events']) ?? 0,
      approvedNotApplied: num(head?.['approved_not_applied']) ?? 0,
      lastIngestAtUtc: str(head?.['last_ingest_at_utc']),
      watermarks: (sets[1] ?? []).map((w) => ({
        sourceKey: str(w['source_key']) ?? '',
        lastEventId: num(w['last_event_id']),
        eventsIngested: num(w['events_ingested']),
        updatedBy: str(w['updated_by']),
        updatedAtUtc: str(w['updated_at_utc']),
      })),
      buildRuns: (sets[2] ?? []).map((b) => ({
        buildRunId: num(b['build_run_id']),
        mode: str(b['mode']),
        changeRequestId: num(b['change_request_id']),
        runStatus: str(b['status']),
        startedAtUtc: str(b['started_at_utc']),
        completedAtUtc: str(b['completed_at_utc']),
        changesApplied: num(b['changes_applied']),
        changesStale: num(b['changes_stale']),
        errorMessage: str(b['error_message']),
      })),
    };
  });
}

// ---------------------------------------------------------------------------
// simulateGoldEvent (spike; removed in MIG-6, D-55)
// ---------------------------------------------------------------------------

const EMPTY_SIMULATE = { eventId: null, buildRunId: null, eventType: null, requestId: null };

export async function runSimulateGoldEvent(
  input: SimulateInput,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<SimulateGoldEventResult> {
  const started = performance.now();
  let c: ReturnType<typeof checkSimulate>;
  try {
    c = checkSimulate(input);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_SIMULATE });
  }
  return act('simulateGoldEvent', 'simulate the SAP event', accessToken, getSqlToken, { ...EMPTY_SIMULATE } as Omit<SimulateGoldEventResult, keyof Envelope>, async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('request_id', sql.BigInt, String(c.requestId))
      .input('event_type', sql.NVarChar(24), c.eventType)
      .input('sap_value', sql.NVarChar(400), c.sapValue)
      .input('emit_result', sql.Bit, 1)
      .execute<Row>('app.usp_gold_simulate_event');
    const row = r.recordset?.[0];
    return {
      eventId: num(row?.['event_id']),
      buildRunId: num(row?.['build_run_id']),
      eventType: str(row?.['event_type']),
      requestId: num(row?.['request_id']),
    };
  });
}
