/**
 * The request screens' reads (APP-4; MIG-3 on the version-2 contract: ATLAS ids, targets, the SAP lifecycle;
 * FINAL_PLAN_2.0/03 sections 3.3, 4.2, 5; read path C, decision D-17).
 *
 *   getRequestQueue        -> app.usp_request_queue        S-2: seven tabs, counts, filters, one page of rows
 *   getRequestDetail       -> app.usp_request_detail       S-3: one request, history (decisions and gold events), related,
 *                                                          route, gold now with the SAP value, live checks, what the caller may do
 *   getMyNotifications     -> app.usp_notification_list    the bell
 *   getRequestFormOptions  -> app.usp_request_form_options the request dialog: the targets of ONE object and their values
 *   getEquipmentRequests   -> app.usp_equipment_requests   S-5: requests about one equipment (and its FLOC) or one FLOC
 *
 * Reads only. The caller comes from the verified token (runner.ts `act`); the rules (which request is in which tab, who
 * may decide, which targets an object offers) are in the T-SQL behind these. Names and counts only in the log.
 * The answers are FLAT interfaces on purpose: the generated contract in types.ts is compared with them.
 */
import sql from 'mssql';

import { ATLAS_ID_MAX, ATLAS_ID_MIN, type CheckRow } from './requests.js';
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
// The answers
// ---------------------------------------------------------------------------

/** One row of a queue (S-2): the columns of app.vw_request_queue. */
export interface QueueRow {
  requestId: number;
  requestRef: string;
  requestStatus: string;
  /** RESPONSIBLE or ACCOUNTABLE while the request waits for a decision, else null. */
  approvalStage: string | null;
  /** DECISION_OPEN, IN_FLIGHT, ATTENTION or CLOSED (09 section 4.5). */
  statusGroup: string;
  entityType: string;
  atlasEntityId: number | null;
  /** SAP equipment number (bigint), as text. */
  equipmentNumber: string | null;
  functionalLocation: string | null;
  /** The Tech ID (V-09). */
  equipmentTagNumber: string | null;
  profitCenterName: string | null;
  fieldCode: string | null;
  targetLabel: string;
  targetTable: string | null;
  columnName: string | null;
  className: string | null;
  characteristicName: string | null;
  changeAction: string | null;
  targetKey: string;
  oldValue: string | null;
  newValue: string | null;
  reason: string | null;
  note: string | null;
  sourceType: string;
  sourceRuleId: string | null;
  sourceRuleVersion: number | null;
  sourceLabel: string;
  requestedBy: string;
  requestedAtUtc: string | null;
  detectedAtUtc: string | null;
  responsibleGroup: string;
  accountableGroup: string;
  returnRecipientType: string | null;
  returnRecipient: string | null;
  ageHours: number | null;
  photoCount: number;
  /** Gold's sync status of the change (PendingSAP, Submitted, InSync, Mismatch, ...); null until gold has it. */
  sapStatus: string | null;
  inHeaterPopulation: boolean;
  approvedAtUtc: string | null;
  closedAtUtc: string | null;
  lastBuildRunId: number | null;
  updatedAtUtc: string | null;
  /** The caller may approve it now: the bulk checkbox. */
  canApprove: boolean;
}

/** The request of S-3: the queue columns (without canApprove) and what the detail view adds. */
export interface DetailRow extends Omit<QueueRow, 'canApprove'> {
  classCode: string | null;
  routeId: number | null;
  creationComment: string | null;
  lastDecisionBy: string | null;
  lastDecisionAtUtc: string | null;
  /** The build's answer of the latest apply: APPLIED, ALREADY_APPLIED, STALE, NOT_ELIGIBLE, ERROR; null before an apply. */
  applyOutcome: string | null;
  appliedAtUtc: string | null;
  appliedBuildRunId: number | null;
  /** Gold's record of the change: the approved value, the SAP value now, and its sync status. */
  approvedValue: string | null;
  sapValueCurrent: string | null;
  sapSyncStatus: string | null;
  /** The EVOLVE line that carried it (null until it was in a file). */
  exportBatchId: number | null;
  exportSheetName: string | null;
  exportExcelRow: number | null;
  exportLineStatus: string | null;
}

export interface EventRow {
  eventId: number;
  eventType: string;
  approvalStage: string | null;
  actor: string;
  actorGroup: string | null;
  occurredAtUtc: string | null;
  comments: string | null;
  statusFrom: string | null;
  statusTo: string | null;
  /** The gold build run of an APPLIED / STALE / SAP event; null for a decision. */
  goldBuildRunId: number | null;
  goldEventId: number | null;
  decidedAs: string | null;
  samePersonBothStages: boolean;
  returnedTo: string | null;
}

export interface ReturnCandidate {
  email: string;
  displayName: string;
  /** SUBMITTER, RESPONSIBLE_GROUP, ACCOUNTABLE_GROUP or YOU. */
  relation: string;
  isYou: boolean;
}

/** Another request on the same object (or, for an equipment, on its FLOC). */
export interface RelatedRow {
  requestId: number;
  requestRef: string;
  requestStatus: string;
  isOpen: boolean;
  entityType: string;
  atlasEntityId: number | null;
  functionalLocation: string | null;
  fieldCode: string | null;
  targetLabel: string;
  targetKey: string;
  sourceLabel: string;
  requestedAtUtc: string | null;
  /** More than 0 is the overlap flag: other open requests on the same target of the same object. */
  otherOpenRequestsSameTarget: number;
  /** SET, ADD_CLASS or REPLACE_CLASS (D-75), and the values, so a list can say "Replace class: A -> B". Null when the
   * procedure does not return them. */
  changeAction: string | null;
  oldValue: string | null;
  newValue: string | null;
}

/** A request about an object (S-5): a related row plus its status group and gold's SAP status. */
export interface ObjectRequestRow extends RelatedRow {
  statusGroup: string;
  sapStatus: string | null;
}

export interface RouteRow {
  routeId: number;
  entityType: string;
  requestAction: string;
  fieldOrCharacteristic: string;
  classScope: string;
  responsibleRole: string;
  accountableRole: string;
}

/** What gold holds now for the object and the requested target. */
export interface GoldRow {
  entityType: string;
  atlasEntityId: number | null;
  equipmentNumber: string | null;
  description: string | null;
  equipmentTagNumber: string | null;
  functionalLocation: string | null;
  profitCenterName: string | null;
  primaryClass: string | null;
  sapSyncStatus: string | null;
  /** The golden value of the target now. */
  targetCurrentValue: string | null;
  targetUnit: string | null;
  /** The SAP value of the target now (gold.applied_change), shown beside the approved value. */
  sapValueCurrent: string | null;
}

export interface Viewer {
  canDecide: boolean;
  decideBlockedReason: string | null;
  canApprove: boolean;
  approveBlockedReason: string | null;
  canResubmit: boolean;
  /** A NEEDS_VALUE request the caller may give its value. */
  canProvideValue: boolean;
  canCancel: boolean;
  /** An admin may retry the apply of an approved request that is not yet in gold (only while a build is connected). */
  canRetryApply: boolean;
  /** Why an admin's "Retry apply" is greyed out (an APPROVED request while no build is connected, D-95); null otherwise. */
  retryApplyBlockedReason: string | null;
  returnToType: string | null;
  returnTo: string | null;
  returnToLabel: string | null;
  stage: string | null;
  decidedAs: string | null;
}

export interface NotificationRow {
  notificationId: number;
  topic: string;
  requestId: number | null;
  requestRef: string | null;
  title: string;
  body: string;
  createdAtUtc: string | null;
  isRead: boolean;
}

/** One target the request dialog offers (app.fn_request_targets, without shadowed or ambiguous rows). */
export interface TargetOption {
  /** The code to send back to createChangeRequest. */
  targetCode: string;
  /** F (catalogued field), H (header column), C (characteristic), K (class to add) or R (class to replace, D-75). */
  targetKind: string;
  fieldCode: string | null;
  label: string;
  targetTable: string;
  columnName: string | null;
  className: string | null;
  characteristicName: string | null;
  changeAction: string;
  /** TEXT, CODE, DECIMAL, INTEGER, DATE or CLASS. */
  dataType: string;
  maxLength: number | null;
  decimals: number | null;
  unit: string | null;
  /** NONE, DOMAIN, CLASS_CHARACTERISTIC or CLASS: whether `values` holds a drop-down for it. */
  listSource: string;
  currentValue: string | null;
  isKeyField: boolean;
  isAdminOnly: boolean;
  /** Admin-only and the caller is not an admin. */
  isBlocked: boolean;
  blockedReason: string | null;
  displayGroup: string;
  displayOrder: number;
}

export interface RequestQueueResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  counts: { responsible: number; accountable: number; returned: number; inSapFlow: number; closed: number; rejected: number; mine: number };
  totalMatches: number;
  hasMore: boolean;
  rows: QueueRow[];
  /** Filter choices over the tab's rows: kind is PROFIT_CENTER, TARGET, RULE or SAP_STATUS. */
  facets: { kind: string; value: string; label: string; n: number }[];
}

export interface RequestDetailResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  request: DetailRow | null;
  events: EventRow[];
  related: RelatedRow[];
  route: RouteRow | null;
  gold: GoldRow | null;
  checks: CheckRow[];
  viewer: Viewer | null;
  returnCandidates: ReturnCandidate[];
}

export interface MyNotificationsResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  unreadCount: number;
  items: NotificationRow[];
}

export interface RequestFormOptionsResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  canSubmit: boolean;
  isAdmin: boolean;
  targets: TargetOption[];
  /** Drop-down values per target code. */
  values: { targetCode: string; value: string; description: string | null; order: number }[];
}

export interface EquipmentRequestsResult {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  userId: string | null;
  timing: Timing;
  totalCount: number;
  rows: ObjectRequestRow[];
}

// ---------------------------------------------------------------------------
// Reading the result sets
// ---------------------------------------------------------------------------

function setsOf(result: { recordsets?: unknown; recordset?: unknown }): Row[][] {
  const all = result.recordsets;
  if (Array.isArray(all)) return all.map((s) => (Array.isArray(s) ? (s as Row[]) : []));
  return Array.isArray(result.recordset) ? [result.recordset as Row[]] : [];
}

const required = (v: unknown): string => str(v) ?? '';
const count = (v: unknown): number => num(v) ?? 0;

function baseRow(r: Row): Omit<QueueRow, 'canApprove'> {
  return {
    requestId: count(r['request_id']),
    requestRef: required(r['request_ref']),
    requestStatus: required(r['request_status']),
    approvalStage: str(r['approval_stage']),
    statusGroup: required(r['status_group']),
    entityType: required(r['entity_type']),
    atlasEntityId: num(r['atlas_entity_id']),
    equipmentNumber: str(r['equipment_number']),
    functionalLocation: str(r['functional_location']),
    equipmentTagNumber: str(r['equipment_tag_number']),
    profitCenterName: str(r['profit_center_name']),
    fieldCode: str(r['field_code']),
    targetLabel: required(r['target_label']),
    targetTable: str(r['target_table']),
    columnName: str(r['column_name']),
    className: str(r['class_name']),
    characteristicName: str(r['characteristic_name']),
    changeAction: str(r['change_action']),
    targetKey: required(r['target_key']),
    oldValue: str(r['old_value']),
    newValue: str(r['new_value']),
    reason: str(r['reason']),
    note: str(r['note']),
    sourceType: required(r['source_type']),
    sourceRuleId: str(r['source_rule_id']),
    sourceRuleVersion: num(r['source_rule_version']),
    sourceLabel: required(r['source_label']),
    requestedBy: required(r['requested_by']),
    requestedAtUtc: str(r['requested_at_utc']),
    detectedAtUtc: str(r['detected_at_utc']),
    responsibleGroup: required(r['responsible_group']),
    accountableGroup: required(r['accountable_group']),
    returnRecipientType: str(r['return_recipient_type']),
    returnRecipient: str(r['return_recipient']),
    ageHours: num(r['age_hours']),
    photoCount: count(r['photo_count']),
    sapStatus: str(r['sap_status']),
    inHeaterPopulation: on(r['in_heater_population']),
    approvedAtUtc: str(r['approved_at_utc']),
    closedAtUtc: str(r['closed_at_utc']),
    lastBuildRunId: num(r['last_build_run_id']),
    updatedAtUtc: str(r['updated_at_utc']),
  };
}

const queueRow = (r: Row): QueueRow => ({ ...baseRow(r), canApprove: on(r['can_approve']) });

const detailRow = (r: Row): DetailRow => ({
  ...baseRow(r),
  classCode: str(r['class_code']),
  routeId: num(r['route_id']),
  creationComment: str(r['creation_comment']),
  lastDecisionBy: str(r['last_decision_by']),
  lastDecisionAtUtc: str(r['last_decision_at_utc']),
  applyOutcome: str(r['apply_outcome']),
  appliedAtUtc: str(r['applied_at_utc']),
  appliedBuildRunId: num(r['applied_build_run_id']),
  approvedValue: str(r['approved_value']),
  sapValueCurrent: str(r['sap_value_current']),
  sapSyncStatus: str(r['sap_sync_status']),
  exportBatchId: num(r['export_batch_id']),
  exportSheetName: str(r['export_sheet_name']),
  exportExcelRow: num(r['export_excel_row']),
  exportLineStatus: str(r['export_line_status']),
});

const eventRow = (r: Row): EventRow => ({
  eventId: count(r['event_id']),
  eventType: required(r['event_type']),
  approvalStage: str(r['approval_stage']),
  actor: required(r['actor']),
  actorGroup: str(r['actor_group']),
  occurredAtUtc: str(r['occurred_at_utc']),
  comments: str(r['comments']),
  statusFrom: str(r['status_from']),
  statusTo: str(r['status_to']),
  goldBuildRunId: num(r['gold_build_run_id']),
  goldEventId: num(r['gold_event_id']),
  decidedAs: str(r['decided_as']),
  samePersonBothStages: on(r['same_person_both_stages']),
  returnedTo: str(r['returned_to']),
});

const candidateRow = (r: Row): ReturnCandidate => ({
  email: required(r['user_email']),
  displayName: str(r['display_name']) ?? required(r['user_email']),
  relation: required(r['relation']),
  isYou: on(r['is_you']),
});

const relatedRow = (r: Row): RelatedRow => ({
  requestId: count(r['request_id']),
  requestRef: required(r['request_ref']),
  requestStatus: required(r['request_status']),
  isOpen: on(r['is_open']),
  entityType: required(r['entity_type']),
  atlasEntityId: num(r['atlas_entity_id']),
  functionalLocation: str(r['functional_location']),
  fieldCode: str(r['field_code']),
  targetLabel: required(r['target_label']),
  targetKey: required(r['target_key']),
  sourceLabel: required(r['source_label']),
  requestedAtUtc: str(r['requested_at_utc']),
  otherOpenRequestsSameTarget: count(r['other_open_requests_same_target']),
  changeAction: str(r['change_action']),
  oldValue: str(r['old_value']),
  newValue: str(r['new_value']),
});

const objectRequestRow = (r: Row): ObjectRequestRow => ({
  ...relatedRow(r),
  statusGroup: required(r['status_group']),
  sapStatus: str(r['sap_status']),
});

const routeRow = (r: Row): RouteRow => ({
  routeId: count(r['route_id']),
  entityType: required(r['entity_type']),
  requestAction: required(r['request_action']),
  fieldOrCharacteristic: required(r['field_or_characteristic']),
  classScope: required(r['class_scope']),
  responsibleRole: required(r['responsible_role']),
  accountableRole: required(r['accountable_role']),
});

const goldRow = (r: Row): GoldRow => ({
  entityType: required(r['entity_type']),
  atlasEntityId: num(r['atlas_entity_id']),
  equipmentNumber: str(r['equipment_number']),
  description: str(r['description']),
  equipmentTagNumber: str(r['equipment_tag_number']),
  functionalLocation: str(r['functional_location']),
  profitCenterName: str(r['profit_center_name']),
  primaryClass: str(r['primary_class']),
  sapSyncStatus: str(r['sap_sync_status']),
  targetCurrentValue: str(r['target_current_value']),
  targetUnit: str(r['target_unit']),
  sapValueCurrent: str(r['sap_value_current']),
});

const checkRow = (r: Row): CheckRow => ({
  order: count(r['check_order']),
  code: required(r['check_code']),
  checkStatus: str(r['check_status']) ?? 'NOT_CHECKED',
  message: required(r['message']),
  checkedAtUtc: str(r['checked_at_utc']),
});

const viewerRow = (r: Row): Viewer => ({
  canDecide: on(r['can_decide']),
  decideBlockedReason: str(r['decide_blocked_reason']),
  canApprove: on(r['can_approve']),
  approveBlockedReason: str(r['approve_blocked_reason']),
  canResubmit: on(r['can_resubmit']),
  canProvideValue: on(r['can_provide_value']),
  canCancel: on(r['can_cancel']),
  canRetryApply: on(r['can_retry_apply']),
  retryApplyBlockedReason: str(r['retry_apply_blocked_reason']),
  returnToType: str(r['return_to_type']),
  returnTo: str(r['return_to']),
  returnToLabel: str(r['return_to_label']),
  stage: str(r['stage']),
  decidedAs: str(r['decided_as']),
});

const notificationRow = (r: Row): NotificationRow => ({
  notificationId: count(r['notification_id']),
  topic: required(r['topic']),
  requestId: num(r['request_id']),
  requestRef: str(r['request_ref']),
  title: required(r['title']),
  body: required(r['body']),
  createdAtUtc: str(r['created_at_utc']),
  isRead: on(r['is_read']),
});

const targetRow = (r: Row): TargetOption => ({
  targetCode: required(r['target_code']),
  targetKind: required(r['target_kind']),
  fieldCode: str(r['field_code']),
  label: required(r['label']),
  targetTable: required(r['target_table']),
  columnName: str(r['column_name']),
  className: str(r['class_name']),
  characteristicName: str(r['characteristic_name']),
  changeAction: required(r['change_action']),
  dataType: required(r['data_type']),
  maxLength: num(r['max_length']),
  decimals: num(r['decimals']),
  unit: str(r['unit']),
  listSource: required(r['list_source']),
  currentValue: str(r['current_value']),
  isKeyField: on(r['is_key_field']),
  isAdminOnly: on(r['is_admin_only']),
  isBlocked: on(r['is_blocked']),
  blockedReason: str(r['blocked_reason']),
  displayGroup: required(r['display_group']),
  displayOrder: count(r['display_order']),
});

// ---------------------------------------------------------------------------
// getRequestQueue
// ---------------------------------------------------------------------------

export const QUEUE_TABS = ['RESPONSIBLE', 'ACCOUNTABLE', 'RETURNED', 'IN_SAP_FLOW', 'CLOSED', 'REJECTED', 'MY_REQUESTS'] as const;
export const POPULATIONS = ['', 'HEATER', 'ALL'] as const;
const MAX_OFFSET = 1_000_000;
const MAX_PAGE = 100;

type QueuePayload = Omit<RequestQueueResult, keyof Envelope>;

const emptyQueue = (): QueuePayload => ({
  counts: { responsible: 0, accountable: 0, returned: 0, inSapFlow: 0, closed: 0, rejected: 0, mine: 0 },
  totalMatches: 0,
  hasMore: false,
  rows: [],
  facets: [],
});

export interface QueueInput {
  tab: string;
  /** Empty = any. */
  profitCenter: string;
  /** A target key from the TARGET facet; empty = any. */
  target: string;
  ruleId: string;
  /** Gold's sync status from the SAP_STATUS facet; empty = any. */
  sapStatus: string;
  /** HEATER (only the heater population) or ALL; empty = ALL. */
  population: string;
  minAgeHours: number;
  noteOnly: number;
  offset: number;
  pageSize: number;
}

interface CheckedQueue {
  tab: string;
  profitCenter: string | null;
  target: string | null;
  ruleId: string | null;
  sapStatus: string | null;
  population: string | null;
  minAgeHours: number | null;
  noteOnly: boolean;
  offset: number;
  pageSize: number;
}

/** Input checks only. Which request belongs in which tab is the procedure's rule. */
export function checkQueue(input: QueueInput): CheckedQueue {
  const minAge = whole('The age filter', input.minAgeHours, 0, 100_000);
  const population = text('The population', input.population ?? '', 10).toUpperCase();
  if (!(POPULATIONS as readonly string[]).includes(population)) throw new InputError('The population must be HEATER or ALL.');
  return {
    tab: word('The tab', input.tab, QUEUE_TABS),
    profitCenter: orNull(text('The profit centre', input.profitCenter, 40)),
    target: orNull(text('The target', input.target ?? '', 200)),
    ruleId: orNull(text('The rule', input.ruleId, 64)),
    sapStatus: orNull(text('The SAP status', input.sapStatus ?? '', 12)),
    population: orNull(population),
    minAgeHours: minAge === 0 ? null : minAge,
    noteOnly: whole('The note filter', input.noteOnly, 0, 1) === 1,
    offset: whole('The offset', input.offset, 0, MAX_OFFSET),
    pageSize: whole('The page size', input.pageSize, 1, MAX_PAGE),
  };
}

export async function runRequestQueue(
  input: QueueInput,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<RequestQueueResult> {
  const started = performance.now();
  let c: CheckedQueue;
  try {
    c = checkQueue(input);
  } catch (err) {
    return invalid(err, started, emptyQueue());
  }
  return act('getRequestQueue', 'read the queue', accessToken, getSqlToken, emptyQueue(), async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('tab', sql.NVarChar(20), c.tab)
      .input('profit_center', sql.NVarChar(40), c.profitCenter)
      .input('target', sql.NVarChar(200), c.target)
      .input('rule_id', sql.NVarChar(64), c.ruleId)
      .input('sap_status', sql.NVarChar(12), c.sapStatus)
      .input('population', sql.NVarChar(10), c.population)
      .input('min_age_hours', sql.Int, c.minAgeHours)
      .input('note_only', sql.Bit, c.noteOnly ? 1 : 0)
      .input('offset', sql.Int, c.offset)
      .input('page_size', sql.Int, c.pageSize)
      .execute<Row>('app.usp_request_queue');
    const sets = setsOf(r);
    const counts = sets[0]?.[0];
    const rows = (sets[2] ?? []).map(queueRow);
    const totalMatches = num(sets[1]?.[0]?.['total_matches']) ?? rows.length;
    console.log(`getRequestQueue: tab=${c.tab} rows=${rows.length} total=${totalMatches}`);
    return {
      counts: {
        responsible: count(counts?.['responsible_count']),
        accountable: count(counts?.['accountable_count']),
        returned: count(counts?.['returned_count']),
        inSapFlow: count(counts?.['in_sap_flow_count']),
        closed: count(counts?.['closed_count']),
        rejected: count(counts?.['rejected_count']),
        mine: count(counts?.['mine_count']),
      },
      totalMatches,
      hasMore: c.offset + rows.length < totalMatches,
      rows,
      facets: (sets[3] ?? []).map((f) => ({
        kind: required(f['facet_kind']),
        value: required(f['facet_value']),
        label: str(f['facet_label']) ?? required(f['facet_value']),
        n: count(f['n']),
      })),
    };
  });
}

// ---------------------------------------------------------------------------
// getRequestDetail
// ---------------------------------------------------------------------------

type DetailPayload = Omit<RequestDetailResult, keyof Envelope>;

const emptyDetail = (): DetailPayload => ({
  request: null,
  events: [],
  related: [],
  route: null,
  gold: null,
  checks: [],
  viewer: null,
  returnCandidates: [],
});

export async function runRequestDetail(
  requestId: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<RequestDetailResult> {
  const started = performance.now();
  let id: number;
  try {
    id = requestIdOf(requestId);
  } catch (err) {
    return invalid(err, started, emptyDetail());
  }
  return act('getRequestDetail', 'read the request', accessToken, getSqlToken, emptyDetail(), async (pool, email) => {
    const r = await pool
      .request()
      .input('request_id', sql.BigInt, String(id))
      .input('actor_email', sql.NVarChar(256), email)
      .execute<Row>('app.usp_request_detail');
    // Eight result sets, always in this order (db/procs/usp_request_detail.sql).
    const sets = setsOf(r);
    const head = sets[0]?.[0];
    const route = sets[3]?.[0];
    const gold = sets[4]?.[0];
    const viewer = sets[6]?.[0];
    const result: DetailPayload = {
      request: head ? detailRow(head) : null,
      events: (sets[1] ?? []).map(eventRow),
      related: (sets[2] ?? []).map(relatedRow),
      route: route ? routeRow(route) : null,
      gold: gold ? goldRow(gold) : null,
      checks: (sets[5] ?? []).map(checkRow),
      viewer: viewer ? viewerRow(viewer) : null,
      returnCandidates: (sets[7] ?? []).map(candidateRow),
    };
    console.log(`getRequestDetail: events=${result.events.length} related=${result.related.length} checks=${result.checks.length}`);
    return result;
  });
}

// ---------------------------------------------------------------------------
// getMyNotifications
// ---------------------------------------------------------------------------

type NotificationsPayload = Omit<MyNotificationsResult, keyof Envelope>;

const emptyNotifications = (): NotificationsPayload => ({ unreadCount: 0, items: [] });

export async function runMyNotifications(
  limit: number,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<MyNotificationsResult> {
  const started = performance.now();
  let n: number;
  try {
    n = whole('The limit', limit, 1, 50);
  } catch (err) {
    return invalid(err, started, emptyNotifications());
  }
  return act('getMyNotifications', 'read the notifications', accessToken, getSqlToken, emptyNotifications(), async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('limit', sql.Int, n)
      .execute<Row>('app.usp_notification_list');
    const sets = setsOf(r);
    const items = (sets[1] ?? []).map(notificationRow);
    const unreadCount = count(sets[0]?.[0]?.['unread_count']);
    console.log(`getMyNotifications: unread=${unreadCount} items=${items.length}`);
    return { unreadCount, items };
  });
}

// ---------------------------------------------------------------------------
// getRequestFormOptions
// ---------------------------------------------------------------------------

type FormOptionsPayload = Omit<RequestFormOptionsResult, keyof Envelope>;

const emptyFormOptions = (): FormOptionsPayload => ({ canSubmit: false, isAdmin: false, targets: [], values: [] });

export interface FormOptionsInput {
  entityType: string;
  atlasEntityId: number;
}

export async function runRequestFormOptions(
  input: FormOptionsInput,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<RequestFormOptionsResult> {
  const started = performance.now();
  let entityType: string, atlasEntityId: number;
  try {
    entityType = word('The entity type', input.entityType, ['EQUIPMENT', 'FLOC']);
    atlasEntityId = whole('The ATLAS id', input.atlasEntityId, ATLAS_ID_MIN, ATLAS_ID_MAX);
  } catch (err) {
    return invalid(err, started, emptyFormOptions());
  }
  return act('getRequestFormOptions', 'read the form options', accessToken, getSqlToken, emptyFormOptions(), async (pool, email) => {
    const r = await pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('entity_type', sql.NVarChar(10), entityType)
      .input('atlas_entity_id', sql.Int, atlasEntityId)
      .execute<Row>('app.usp_request_form_options');
    const sets = setsOf(r);
    const who = sets[2]?.[0];
    const result: FormOptionsPayload = {
      canSubmit: on(who?.['can_submit']),
      isAdmin: on(who?.['is_admin']),
      targets: (sets[0] ?? []).map(targetRow),
      values: (sets[1] ?? []).map((v) => ({
        targetCode: required(v['target_code']),
        value: required(v['value']),
        description: str(v['description']),
        order: count(v['sort_order']),
      })),
    };
    console.log(`getRequestFormOptions: targets=${result.targets.length} values=${result.values.length}`);
    return result;
  });
}

// ---------------------------------------------------------------------------
// getEquipmentRequests
// ---------------------------------------------------------------------------

type EquipmentRequestsPayload = Omit<EquipmentRequestsResult, keyof Envelope>;

const emptyEquipmentRequests = (): EquipmentRequestsPayload => ({ totalCount: 0, rows: [] });

export interface EquipmentRequestsInput {
  entityType: string;
  atlasEntityId: number;
}

export async function runEquipmentRequests(
  input: EquipmentRequestsInput,
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<EquipmentRequestsResult> {
  const started = performance.now();
  let entityType: string, atlasEntityId: number;
  try {
    entityType = word('The entity type', input.entityType, ['EQUIPMENT', 'FLOC']);
    atlasEntityId = whole('The ATLAS id', input.atlasEntityId, ATLAS_ID_MIN, ATLAS_ID_MAX);
  } catch (err) {
    return invalid(err, started, emptyEquipmentRequests());
  }
  return act('getEquipmentRequests', 'read the requests', accessToken, getSqlToken, emptyEquipmentRequests(), async (pool) => {
    const r = await pool
      .request()
      .input('entity_type', sql.NVarChar(10), entityType)
      .input('atlas_entity_id', sql.Int, atlasEntityId)
      .execute<Row>('app.usp_equipment_requests');
    const sets = setsOf(r);
    const rows = (sets[1] ?? []).map(objectRequestRow);
    const totalCount = num(sets[0]?.[0]?.['total_count']) ?? rows.length;
    console.log(`getEquipmentRequests: rows=${rows.length} total=${totalCount}`);
    return { totalCount, rows };
  });
}
