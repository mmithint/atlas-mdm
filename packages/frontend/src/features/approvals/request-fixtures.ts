/**
 * Synthetic answers for the request-detail tests. Everything here is invented (SYN- identifiers, addresses
 * ending @example.test); nothing comes from the client.
 */
import type { CheckRow, DetailRow, EventRow, GoldRow, RelatedRow, RequestView, ReturnCandidate, RouteRow, Viewer } from './request-api';

export function detailRow(over: Partial<DetailRow> = {}): DetailRow {
  return {
    requestId: 12,
    requestRef: 'CR-000012',
    requestStatus: 'PENDING_RESPONSIBLE',
    approvalStage: 'RESPONSIBLE',
    entityType: 'EQUIPMENT',
    statusGroup: 'OPEN',
    atlasEntityId: -7,
    equipmentNumber: 'SYN-EQ-0007',
    functionalLocation: 'SYN-FL-0007',
    equipmentTagNumber: 'SYN-TAG-0007',
    profitCenterName: 'SYN PROFIT CENTRE',
    fieldCode: 'MANUFACTURER',
    targetLabel: 'Manufacturer',
    targetTable: 'EQUIPMENT',
    columnName: 'manufacturer',
    className: null,
    characteristicName: null,
    changeAction: 'UPDATE',
    targetKey: 'F:MANUFACTURER',
    oldValue: 'SYNTHETIC MFR A',
    newValue: 'SYNTHETIC MFR B',
    reason: 'Nameplate photo shows a different maker',
    note: null,
    sourceType: 'MANUAL',
    sourceRuleId: null,
    sourceRuleVersion: null,
    sourceLabel: 'Manual request',
    requestedBy: 't3.requester@example.test',
    requestedAtUtc: '2026-11-17T09:30:00.000Z',
    detectedAtUtc: null,
    responsibleGroup: 'SYN-RESPONSIBLE-GROUP',
    accountableGroup: 'SYN-ACCOUNTABLE-GROUP',
    returnRecipientType: null,
    returnRecipient: null,
    ageHours: 5,
    photoCount: 0,
    sapStatus: null,
    inHeaterPopulation: true,
    approvedAtUtc: null,
    closedAtUtc: null,
    lastBuildRunId: null,
    updatedAtUtc: '2026-11-17T09:30:00.000Z',
    classCode: 'HEATER',
    routeId: 3,
    creationComment: 'Checked on site',
    lastDecisionBy: null,
    lastDecisionAtUtc: null,
    applyOutcome: null,
    appliedAtUtc: null,
    appliedBuildRunId: null,
    approvedValue: null,
    sapValueCurrent: null,
    sapSyncStatus: null,
    exportBatchId: null,
    exportSheetName: null,
    exportExcelRow: null,
    exportLineStatus: null,
    ...over,
  };
}

export function eventRow(n: number, over: Partial<EventRow> = {}): EventRow {
  return {
    eventId: n,
    eventType: 'CREATED',
    approvalStage: null,
    actor: 't3.requester@example.test',
    actorGroup: null,
    occurredAtUtc: '2026-11-17T09:30:00.000Z',
    comments: 'Checked on site',
    statusFrom: null,
    statusTo: 'PENDING_RESPONSIBLE',
    decidedAs: null,
    samePersonBothStages: false,
    returnedTo: null,
    goldBuildRunId: null,
    goldEventId: null,
    ...over,
  };
}

export function relatedRow(n: number, over: Partial<RelatedRow> = {}): RelatedRow {
  return {
    requestId: n,
    requestRef: `CR-${String(n).padStart(6, '0')}`,
    requestStatus: 'PENDING_ACCOUNTABLE',
    isOpen: true,
    entityType: 'EQUIPMENT',
    atlasEntityId: -7,
    functionalLocation: 'SYN-FL-0007',
    fieldCode: 'MODEL_NUMBER',
    targetLabel: 'Model number',
    targetKey: 'F:MODEL_NUMBER',
    sourceLabel: 'Field submission',
    requestedAtUtc: '2026-11-16T08:00:00.000Z',
    otherOpenRequestsSameTarget: 0,
    changeAction: 'SET',
    oldValue: 'SYN-MODEL-1',
    newValue: 'SYN-MODEL-2',
    ...over,
  };
}

export function goldRow(over: Partial<GoldRow> = {}): GoldRow {
  return {
    entityType: 'EQUIPMENT',
    atlasEntityId: -7,
    equipmentNumber: 'SYN-EQ-0007',
    description: 'SYNTHETIC HEATER 0007',
    equipmentTagNumber: 'SYN-TAG-0007',
    functionalLocation: 'SYN-FL-0007',
    profitCenterName: 'SYN PROFIT CENTRE',
    primaryClass: 'SYN_HEATER_CLASS',
    sapSyncStatus: null,
    targetCurrentValue: 'SYNTHETIC MFR A',
    targetUnit: null,
    sapValueCurrent: 'SYNTHETIC MFR A',
    ...over,
  };
}

export function routeRow(over: Partial<RouteRow> = {}): RouteRow {
  return {
    routeId: 3,
    entityType: 'EQUIPMENT',
    requestAction: 'UPDATE',
    fieldOrCharacteristic: '*',
    classScope: 'ANY',
    responsibleRole: 'Operations-IOC',
    accountableRole: 'SAPBusinessSupport',
    ...over,
  };
}

const CHECKED = '2026-11-17T14:00:00.000Z';

/** The seven checks in the server's order; pass `over` to change one by code. */
export function checkRows(over: Record<string, Partial<CheckRow>> = {}): CheckRow[] {
  const base: [string, string][] = [
    ['ASSOCIATION_MATCH', 'the heater is still at the location the request was raised at'],
    ['OLD_VALUE_CURRENT', 'the current value is still the one the request expected'],
    ['VALUE_ALLOWED', 'the value is acceptable'],
    ['UNITS_EXPLICIT', 'not applicable'],
    ['NO_CONFLICTING_OPEN_REQUEST', 'no other open request proposes a different value'],
    ['USER_ELIGIBLE_FOR_STAGE', 'you may decide this stage'],
    ['BUILD_WILL_ACCEPT', 'nothing the app can see would make the gold build refuse this change'],
  ];
  return base.map(([code, message], i) => ({ order: i + 1, code, checkStatus: 'PASS', message, checkedAtUtc: CHECKED, ...over[code] }));
}

export function viewer(over: Partial<Viewer> = {}): Viewer {
  return {
    canDecide: true,
    decideBlockedReason: null,
    canApprove: true,
    approveBlockedReason: null,
    canResubmit: false,
    canProvideValue: false,
    canCancel: false,
    canRetryApply: false,
    retryApplyBlockedReason: null,
    returnToType: 'USER',
    returnTo: 't3.requester@example.test',
    returnToLabel: 'T3 requester',
    stage: 'RESPONSIBLE',
    decidedAs: 'GROUP_MEMBER',
    ...over,
  };
}

/** Who the Return dialog offers: the submitter, a member of each group, and the person themselves. */
export function returnCandidates(): ReturnCandidate[] {
  return [
    { email: 't3.requester@example.test', displayName: 'T3 requester', relation: 'SUBMITTER', isYou: false },
    { email: 't3.responsible@example.test', displayName: 'T3 responsible', relation: 'RESPONSIBLE_GROUP', isYou: true },
    { email: 't3.accountable@example.test', displayName: 'T3 accountable', relation: 'ACCOUNTABLE_GROUP', isYou: false },
  ];
}

export function requestView(over: Partial<RequestView> = {}): RequestView {
  return {
    request: detailRow(),
    events: [eventRow(1)],
    related: [],
    route: routeRow(),
    gold: goldRow(),
    checks: checkRows(),
    viewer: viewer(),
    returnCandidates: returnCandidates(),
    evidence: {
      createdAtUtc: '2026-11-17T09:30:00.000Z',
      createdBy: 't3.requester@example.test',
      detailsJson: JSON.stringify({
        event: 'CREATED',
        source_type: 'MANUAL',
        entity_type: 'EQUIPMENT',
        entity_key: 'SYN-EQ-0007',
        route_used: 'FIELD',
        golden_version_id: 4,
        baseline_as_of_utc: '2026-11-01T00:00:00.000Z',
        evidence: { seen_on: 'nameplate', photo_taken: true },
      }),
    },
    evidenceError: null,
    ...over,
  };
}
