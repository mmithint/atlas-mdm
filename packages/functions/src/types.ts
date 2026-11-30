/**
 * Function schema types for RayfinClient.
 *
 * AUTO-GENERATED — do not edit manually.
 * Re-generated automatically when function source files change.
 *
 * If this file is not updating automatically, run:
 *   rayfin dev functions apply
 *
 * The schema is a closed object type: only the function names listed
 * below are accepted by RayfinClient.functions.<name>.invoke(...).
 * Adding, renaming, or changing the signature of a udf.func() call
 * regenerates this file and surfaces type errors at every consumer.
 *
 * IMPORTANT: This file must NOT import any Node.js packages — it is
 * resolved by the frontend app's TypeScript compiler.
 */

export type AppFunctionsSchema = {
  getMyProfile: {
    input: Record<string, never>;
    output: { status: 'OK' | 'NOT_REGISTERED' | 'NOT_AUTHENTICATED'; userId: null | string; email: null | string; displayName: null | string; roles: string[]; groups: string[]; canView: boolean; canSubmitRequests: boolean; canEditRules: boolean; canPublishRules: boolean; canResponsibleApprove: boolean; canAccountableApprove: boolean; canManageAdmin: boolean; responsibleScope: { allOrcm: boolean; profitCenters: string[] }; accountableScope: { allOrcm: boolean; profitCenters: string[] } };
  };
  searchEquipment: {
    input: { mode: string; searchColumn: string; searchText: string; facility: string; sortColumn: string; sortDirection: string; offset: number; pageSize: number; population: string; filtersJson: string };
    output: { rows: { atlasEquipmentId: number; equipmentNumber: null | string; equipmentNumberText: null | string; equipmentDescription: null | string; equipmentTagNumber: null | string; functionalLocation: null | string; atlasFlocId: null | number; flocDescription: null | string; parentFunctionalLocation: null | string; primaryEquipClass: null | string; classCount: number; classType: null | string; objectType: null | string; primaryFlocClass: null | string; manufacturer: null | string; modelNumber: null | string; manufacturerSerialNumber: null | string; equipmentUserStatus: null | string; userStatusPrimary: null | string; profitCenterName: null | string; plannerGroup: null | string; planningPlant: null | string; criticality: null | string; recordOrigin: null | string; sapSyncStatus: null | string; isDeleted: null | false | true; isInactive: null | false | true; inHeaterPopulation: boolean; populationSubgroup: null | string; firedUnfired: null | string; heatDuty: null | string; openRequestCount: number; pendingSapCount: number; invalidRuleCount: null | number; verificationPct: null | number; rebuiltAtUtc: null | string }[]; totalMatches: number; hasMore: boolean; truncated: boolean; timing: { connectMs: number; queryMs: number; totalMs: number }; error: null | string };
  };
  getEquipmentDetail: {
    input: { atlasEquipmentId: number };
    output: { found: boolean; equipment: null | { atlasEquipmentId: number; equipmentNumber: null | string; equipmentNumberText: null | string; equipmentDescription: null | string; equipmentTagNumber: null | string; functionalLocation: null | string; atlasFlocId: null | number; flocDescription: null | string; parentFunctionalLocation: null | string; primaryEquipClass: null | string; classCount: number; classType: null | string; objectType: null | string; primaryFlocClass: null | string; manufacturer: null | string; modelNumber: null | string; manufacturerSerialNumber: null | string; equipmentUserStatus: null | string; userStatusPrimary: null | string; profitCenterName: null | string; plannerGroup: null | string; planningPlant: null | string; criticality: null | string; recordOrigin: null | string; sapSyncStatus: null | string; isDeleted: null | false | true; isInactive: null | false | true; inHeaterPopulation: boolean; populationSubgroup: null | string; firedUnfired: null | string; heatDuty: null | string; openRequestCount: number; pendingSapCount: number; invalidRuleCount: null | number; verificationPct: null | number; rebuiltAtUtc: null | string }; floc: null | { atlasFlocId: number; functionalLocation: string; flocDescription: null | string; parentFunctionalLocation: null | string; profitCenterName: null | string; userStatusPrimary: null | string; primaryFlocClass: null | string; sapSyncStatus: null | string }; classes: { classSeq: number; className: string; classDescription: null | string; isPrimary: boolean; sapSyncStatus: null | string }[]; characteristics: { className: string; characteristic: string; description: null | string; dataType: null | string; length: null | number; decimals: null | number; unit: null | string; hasValueList: boolean; currentValue: null | string; sapSyncStatus: null | string; hasDefinition: boolean }[]; openChanges: { requestId: number; requestRef: string; requestStatus: string; statusGroup: string; targetLabel: string; targetKey: string; oldValue: null | string; newValue: null | string; sapStatus: null | string; requestedAtUtc: null | string }[]; ownership: { fieldOwnershipKey: string; entityType: null | string; fieldCode: null | string; label: null | string; responsibleRole: null | string; accountableRole: null | string; routeId: null | number }[]; ruleStatus: { ruleId: string; ruleVersion: null | number; ruleName: null | string; severity: null | string; requestMode: null | string; ruleStatus: string; runId: null | string; checkedAtUtc: null | string; resultCount: number; resultId: null | string; violationDescription: null | string; note: null | string; currentValue: null | string; proposedValue: null | string; fixTargetCode: null | string; fixTargetLabel: null | string; fixValue: null | string; requestId: null | number; requestRef: null | string; requestStatus: null | string; requestOutcome: null | string }[]; timing: { connectMs: number; queryMs: number; totalMs: number }; error: null | string };
  };
  getFlocDetail: {
    input: { atlasFlocId: number };
    output: { found: boolean; floc: null | { atlasFlocId: number; functionalLocation: string; flocDescription: null | string; parentAtlasFlocId: null | number; parentFunctionalLocation: null | string; functionalLocationCategory: null | string; hierarchyDepth: null | number; profitCenterName: null | string; plannerGroup: null | string; userStatusPrimary: null | string; latitude: null | string; longitude: null | string; primaryFlocClass: null | string; sapSyncStatus: null | string }; classes: { classSeq: number; className: string; classDescription: null | string; isPrimary: boolean; sapSyncStatus: null | string }[]; characteristics: { className: string; characteristic: string; description: null | string; dataType: null | string; length: null | number; decimals: null | number; unit: null | string; hasValueList: boolean; currentValue: null | string; sapSyncStatus: null | string; hasDefinition: boolean }[]; equipment: { atlasEquipmentId: number; equipmentNumber: null | string; equipmentDescription: null | string; equipmentTagNumber: null | string; primaryEquipClass: null | string; inHeaterPopulation: boolean; openRequestCount: number }[]; children: { atlasFlocId: number; functionalLocation: string; flocDescription: null | string }[]; openChanges: { requestId: number; requestRef: string; requestStatus: string; statusGroup: string; targetLabel: string; targetKey: string; oldValue: null | string; newValue: null | string; sapStatus: null | string; requestedAtUtc: null | string }[]; timing: { connectMs: number; queryMs: number; totalMs: number }; error: null | string };
  };
  createChangeRequest: {
    input: { source: string; entityType: string; atlasEntityId: number; targetCode: string; oldValue: string; newValue: string; reason: string; comment: string; evidenceJson: string };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; requestId: null | number; requestRef: null | string; outcome: null | string; responsibleGroup: null | string; accountableGroup: null | string };
  };
  decideRequest: {
    input: { requestId: number; decision: string; comment: string; expectedStatus: string; returnTo: string };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; requestId: null | number; requestRef: null | string; decision: null | string; previousStatus: null | string; newStatus: null | string; stage: null | string; needsApply: boolean; apply: null | { outcome: string; syncStatus: null | string; newStatus: null | string; buildRunId: null | number; message: null | string } };
  };
  bulkApprove: {
    input: { requestIds: string; comment: string };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; decided: number; skipped: number; results: { requestId: null | number; requestRef: null | string; outcome: string; newStatus: null | string; reason: null | string; apply: null | { outcome: string; syncStatus: null | string; newStatus: null | string; buildRunId: null | number; message: null | string } }[] };
  };
  resubmitRequest: {
    input: { requestId: number; newValue: string; comment: string; reason: string };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; requestId: null | number; requestRef: null | string; newStatus: null | string; newValue: null | string };
  };
  cancelRequest: {
    input: { requestId: number; comment: string };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; requestId: null | number; requestRef: null | string; previousStatus: null | string; newStatus: null | string };
  };
  getRequestChecks: {
    input: { requestId: number };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; requestStatus: null | string; checks: { order: number; code: string; checkStatus: string; message: string; checkedAtUtc: null | string }[] };
  };
  getRequestEvidence: {
    input: { requestId: number };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; requestRef: null | string; createdAtUtc: null | string; createdBy: null | string; detailsJson: null | string };
  };
  getRequestQueue: {
    input: { tab: string; profitCenter: string; target: string; ruleId: string; sapStatus: string; population: string; minAgeHours: number; noteOnly: number; offset: number; pageSize: number };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; counts: { responsible: number; accountable: number; returned: number; inSapFlow: number; closed: number; rejected: number; mine: number }; totalMatches: number; hasMore: boolean; rows: { requestId: number; requestRef: string; requestStatus: string; approvalStage: null | string; statusGroup: string; entityType: string; atlasEntityId: null | number; equipmentNumber: null | string; functionalLocation: null | string; equipmentTagNumber: null | string; profitCenterName: null | string; fieldCode: null | string; targetLabel: string; targetTable: null | string; columnName: null | string; className: null | string; characteristicName: null | string; changeAction: null | string; targetKey: string; oldValue: null | string; newValue: null | string; reason: null | string; note: null | string; sourceType: string; sourceRuleId: null | string; sourceRuleVersion: null | number; sourceLabel: string; requestedBy: string; requestedAtUtc: null | string; detectedAtUtc: null | string; responsibleGroup: string; accountableGroup: string; returnRecipientType: null | string; returnRecipient: null | string; ageHours: null | number; photoCount: number; sapStatus: null | string; inHeaterPopulation: boolean; approvedAtUtc: null | string; closedAtUtc: null | string; lastBuildRunId: null | number; updatedAtUtc: null | string; canApprove: boolean }[]; facets: { kind: string; value: string; label: string; n: number }[] };
  };
  getRequestDetail: {
    input: { requestId: number };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; request: null | { classCode: null | string; routeId: null | number; creationComment: null | string; lastDecisionBy: null | string; lastDecisionAtUtc: null | string; applyOutcome: null | string; appliedAtUtc: null | string; appliedBuildRunId: null | number; approvedValue: null | string; sapValueCurrent: null | string; sapSyncStatus: null | string; exportBatchId: null | number; exportSheetName: null | string; exportExcelRow: null | number; exportLineStatus: null | string; requestId: number; requestRef: string; requestStatus: string; approvalStage: null | string; statusGroup: string; entityType: string; atlasEntityId: null | number; equipmentNumber: null | string; functionalLocation: null | string; equipmentTagNumber: null | string; profitCenterName: null | string; fieldCode: null | string; targetLabel: string; targetTable: null | string; columnName: null | string; className: null | string; characteristicName: null | string; changeAction: null | string; targetKey: string; oldValue: null | string; newValue: null | string; reason: null | string; note: null | string; sourceType: string; sourceRuleId: null | string; sourceRuleVersion: null | number; sourceLabel: string; requestedBy: string; requestedAtUtc: null | string; detectedAtUtc: null | string; responsibleGroup: string; accountableGroup: string; returnRecipientType: null | string; returnRecipient: null | string; ageHours: null | number; photoCount: number; sapStatus: null | string; inHeaterPopulation: boolean; approvedAtUtc: null | string; closedAtUtc: null | string; lastBuildRunId: null | number; updatedAtUtc: null | string }; events: { eventId: number; eventType: string; approvalStage: null | string; actor: string; actorGroup: null | string; occurredAtUtc: null | string; comments: null | string; statusFrom: null | string; statusTo: null | string; goldBuildRunId: null | number; goldEventId: null | number; decidedAs: null | string; samePersonBothStages: boolean; returnedTo: null | string }[]; related: { requestId: number; requestRef: string; requestStatus: string; isOpen: boolean; entityType: string; atlasEntityId: null | number; functionalLocation: null | string; fieldCode: null | string; targetLabel: string; targetKey: string; sourceLabel: string; requestedAtUtc: null | string; otherOpenRequestsSameTarget: number; changeAction: null | string; oldValue: null | string; newValue: null | string }[]; route: null | { routeId: number; entityType: string; requestAction: string; fieldOrCharacteristic: string; classScope: string; responsibleRole: string; accountableRole: string }; gold: null | { entityType: string; atlasEntityId: null | number; equipmentNumber: null | string; description: null | string; equipmentTagNumber: null | string; functionalLocation: null | string; profitCenterName: null | string; primaryClass: null | string; sapSyncStatus: null | string; targetCurrentValue: null | string; targetUnit: null | string; sapValueCurrent: null | string }; checks: { order: number; code: string; checkStatus: string; message: string; checkedAtUtc: null | string }[]; viewer: null | { canDecide: boolean; decideBlockedReason: null | string; canApprove: boolean; approveBlockedReason: null | string; canResubmit: boolean; canProvideValue: boolean; canCancel: boolean; canRetryApply: boolean; retryApplyBlockedReason: null | string; returnToType: null | string; returnTo: null | string; returnToLabel: null | string; stage: null | string; decidedAs: null | string }; returnCandidates: { email: string; displayName: string; relation: string; isYou: boolean }[] };
  };
  getMyNotifications: {
    input: { limit: number };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; unreadCount: number; items: { notificationId: number; topic: string; requestId: null | number; requestRef: null | string; title: string; body: string; createdAtUtc: null | string; isRead: boolean }[] };
  };
  getRequestFormOptions: {
    input: { entityType: string; atlasEntityId: number };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; canSubmit: boolean; isAdmin: boolean; targets: { targetCode: string; targetKind: string; fieldCode: null | string; label: string; targetTable: string; columnName: null | string; className: null | string; characteristicName: null | string; changeAction: string; dataType: string; maxLength: null | number; decimals: null | number; unit: null | string; listSource: string; currentValue: null | string; isKeyField: boolean; isAdminOnly: boolean; isBlocked: boolean; blockedReason: null | string; displayGroup: string; displayOrder: number }[]; values: { targetCode: string; value: string; description: null | string; order: number }[] };
  };
  getEquipmentRequests: {
    input: { entityType: string; atlasEntityId: number };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; totalCount: number; rows: { statusGroup: string; sapStatus: null | string; requestId: number; requestRef: string; requestStatus: string; isOpen: boolean; entityType: string; atlasEntityId: null | number; functionalLocation: null | string; fieldCode: null | string; targetLabel: string; targetKey: string; sourceLabel: string; requestedAtUtc: null | string; otherOpenRequestsSameTarget: number; changeAction: null | string; oldValue: null | string; newValue: null | string }[] };
  };
  refreshGoldStatus: {
    input: { maxEvents: number };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; sourceKey: null | string; eventsRead: number; lastEventId: null | number; statusChanges: number; duplicates: number; unknownRequests: number };
  };
  retryApply: {
    input: { requestId: number };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; requestId: null | number; outcome: null | string; syncStatus: null | string; newStatus: null | string; buildRunId: null | number; message: null | string };
  };
  getGoldStatus: {
    input: Record<string, never>;
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; goldSource: null | string; goldSourceSetting: null | string; l1Views: number; l1OnMirror: number; l1OnGold: number; pendingEvents: number; approvedNotApplied: number; lastIngestAtUtc: null | string; buildSource: null | string; rulesSource: null | string; watermarks: { sourceKey: string; lastEventId: null | number; eventsIngested: null | number; updatedBy: null | string; updatedAtUtc: null | string }[]; buildRuns: { buildRunId: null | number; mode: null | string; changeRequestId: null | number; runStatus: null | string; startedAtUtc: null | string; completedAtUtc: null | string; changesApplied: null | number; changesStale: null | number; errorMessage: null | string }[] };
  };
  getAdminPeople: {
    input: Record<string, never>;
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { people: { identityId: number; email: string; displayName: null | string; status: string; isLinked: boolean; isAdmin: boolean; invitedBy: null | string; invitedAtUtc: null | string; boundBy: null | string; boundAtUtc: null | string; groupKeys: string[]; directRoles: string[]; }[]; accessRequests: { accessRequestId: number; userId: string; reportedEmail: string; reportedName: null | string; requestedAtUtc: null | string; status: string; matchedIdentityId: null | number; matchedEmail: null | string; decidedBy: null | string; decidedAtUtc: null | string; decisionNote: null | string; }[]; };
  };
  saveAdminPerson: {
    input: { mode: string; email: string; displayName: string; groupKeys: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { key: null | string; isActive: null | false | true; };
  };
  decideAccessRequest: {
    input: { accessRequestId: number; decision: string; identityId: number; note: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { key: null | string; isActive: null | false | true; };
  };
  getAdminGroups: {
    input: Record<string, never>;
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { groups: { groupKey: string; displayName: string; groupSource: null | string; isActive: boolean; roles: string; activeMemberCount: number; registeredMemberCount: number; }[]; memberships: { groupKey: string; email: string; displayName: null | string; isActive: boolean; personStatus: string; addedBy: null | string; addedAtUtc: null | string; }[]; };
  };
  setGroupMembership: {
    input: { groupKey: string; email: string; isMember: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { key: null | string; isActive: null | false | true; };
  };
  getAdminAssignments: {
    input: Record<string, never>;
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { assignments: { assignmentId: number; principalType: string; principalKey: string; principalDisplayName: null | string; roleName: string; scopeType: string; profitCenters: string[]; plannerGroupDescription: null | string; isActive: boolean; }[]; profitCenters: string[]; };
  };
  saveRoleAssignment: {
    input: { mode: string; assignmentId: number; principalType: string; principalKey: string; roleName: string; scopeType: string; profitCenters: string; plannerGroup: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { key: null | string; isActive: null | false | true; };
  };
  getAdminRoles: {
    input: Record<string, never>;
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { roles: { roleName: string; description: null | string; flags: string[]; isActive: boolean; assignmentCount: number; }[]; aliases: { aliasName: string; roleName: string; isAssumption: boolean; relatedQuestion: null | string; note: null | string; }[]; };
  };
  saveRole: {
    input: { mode: string; roleName: string; description: string; flags: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { key: null | string; isActive: null | false | true; };
  };
  getAdminRoutes: {
    input: Record<string, never>;
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { routes: { routeId: number; routeKey: null | string; entityType: string; requestAction: string; fieldOrCharacteristic: string; classScope: string; classCodes: string[]; responsibleRole: string; accountableRole: string; isActive: boolean; }[]; ownership: { fieldOwnershipKey: string; entityType: null | string; fieldCode: null | string; label: null | string; responsibleRole: null | string; accountableRole: null | string; routeId: null | number; }[]; routeCheck: { routeCheckKey: string; routeId: number; entityType: string; requestAction: string; fieldOrCharacteristic: string; classScope: string; profitCenterName: string; responsibleRole: null | string; responsibleGroup: string; responsibleMemberCount: number; accountableRole: null | string; accountableGroup: string; accountableMemberCount: number; isResolved: boolean; hasTwoMembers: boolean; }[]; stageRoles: { name: string; kind: string; roleName: string; isActive: boolean; }[]; };
  };
  saveRoute: {
    input: { mode: string; routeId: number; entityType: string; requestAction: string; fieldOrCharacteristic: string; classScope: string; classCodes: string; responsibleRole: string; accountableRole: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { key: null | string; isActive: null | false | true; };
  };
  getAdminReference: {
    input: { area: string; domain: string; className: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { area: null | string; rows: { [k: string]: null | string | number | false | true; }[]; values: { [k: string]: null | string | number | false | true; }[]; rowCount: number; truncated: boolean; isConfigured: null | false | true; };
  };
  getRoleSearchColumns: {
    input: Record<string, never>;
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { mappings: { roleName: string; columnKey: string; position: number; updatedBy: null | string; updatedAtUtc: null | string; }[]; allowedColumns: string[]; };
  };
  saveRoleSearchColumns: {
    input: { roleName: string; columnKeysJson: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { key: null | string; isActive: null | false | true; };
  };
  getMySearchColumns: {
    input: Record<string, never>;
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { columns: { columnKey: string; position: number; }[]; };
  };
  getAdminAudit: {
    input: { area: string; changedBy: string; fromUtc: string; toUtc: string; page: number; pageSize: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { rows: { auditId: number; changedAtUtc: null | string; changedBy: string; area: string; objectKey: string; action: string; oldValueJson: null | string; newValueJson: null | string; }[]; totalCount: number; };
  };
  requestAccess: {
    input: { reportedEmail: string; reportedName: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { accessRequestId: null | number; requestStatus: null | string; requestedAtUtc: null | string; isNew: boolean; };
  };
  getMyAccessRequest: {
    input: Record<string, never>;
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { accessRequestId: null | number; requestStatus: null | string; requestedAtUtc: null | string; decidedAtUtc: null | string; decisionNote: null | string; };
  };
  listRules: {
    input: Record<string, never>;
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; rulesSource: null | string; canEditRules: boolean; canPublishRules: boolean; canRunRules: boolean; rules: { ruleId: string; catalogStatus: string; shownVersion: null | number; currentVersion: null | number; latestVersion: null | number; hasDraft: boolean; ruleName: null | string; description: null | string; entityType: null | string; severity: null | string; requestMode: null | string; ownerGroup: null | string; resolutionGroup: null | string; classes: null | string; testedAtUtc: null | string; testedBy: null | string; publishedAtUtc: null | string; publishedBy: null | string; lastRunId: null | string; lastRunStatus: null | string; lastRunAtUtc: null | string; lastRunError: null | string; validRunId: null | string; validRunAtUtc: null | string; resultCount: null | number; objectCount: null | number; requestsCreated: null | number; requestsSuppressed: null | number }[] };
  };
  getRuleDefinition: {
    input: { ruleId: string; ruleVersion: number };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; found: boolean; version: null | { ruleId: string; ruleVersion: number; ruleName: null | string; description: null | string; entityType: null | string; severity: null | string; requestMode: null | string; queryText: null | string; queryHash: null | string; status: null | string; testedHash: null | string; testRowCount: null | number; testCheckStatus: null | string; testCheckMessage: null | string; fixtureStatus: null | string; testedBy: null | string; testedAtUtc: null | string; effectiveFromUtc: null | string; effectiveToUtc: null | string; ownerGroup: null | string; resolutionGroup: null | string; changeReason: null | string; createdBy: null | string; createdAtUtc: null | string; updatedBy: null | string; updatedAtUtc: null | string; publishedBy: null | string; publishedAtUtc: null | string; isInForce: boolean; testIsCurrent: boolean; rulesSource: null | string }; classes: { entityType: string; classCode: string }[]; versions: { ruleVersion: number; status: null | string; changeReason: null | string; updatedBy: null | string; updatedAtUtc: null | string; publishedBy: null | string; publishedAtUtc: null | string; effectiveFromUtc: null | string; effectiveToUtc: null | string; queryHash: null | string; isInForce: boolean }[]; runs: { runId: string; ruleVersion: null | number; triggerSource: null | string; runStatus: null | string; startedAtUtc: null | string; completedAtUtc: null | string; durationMs: null | number; errorMessage: null | string; resultCount: number; objectCount: number; inPopulation: number; outsidePopulation: number; requestsCreated: number; requestsSuppressed: number; notTurned: number; notProcessed: number; sampleAtlasIds: null | string }[]; rights: { mayEdit: boolean; mayPreview: boolean; mayPublish: boolean; isAdmin: boolean; openDraftVersion: null | number }; fixtures: { entityType: string; atlasEntityId: number; expectedOutcome: string; note: null | string }[] };
  };
  getRuleResults: {
    input: { ruleId: string; runId: string; population: string; offset: number; pageSize: number };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; runId: null | string; ruleVersion: null | number; runStatus: null | string; startedAtUtc: null | string; completedAtUtc: null | string; totalRows: number; hasMore: boolean; rows: { resultId: string; entityType: string; atlasEntityId: number; objectNumber: null | string; techId: null | string; objectDescription: null | string; functionalLocation: null | string; profitCenterName: null | string; inHeaterPopulation: boolean; targetTable: null | string; columnName: null | string; className: null | string; characteristicName: null | string; currentValue: null | string; proposedValue: null | string; violationDescription: null | string; note: null | string; requestMode: null | string; outcome: null | string; requestId: null | number; requestRef: null | string; requestStatus: null | string }[] };
  };
  saveRuleDraft: {
    input: { isNew: number; ruleId: string; ruleName: string; description: string; entityType: string; severity: string; requestMode: string; queryText: string; ownerGroup: string; resolutionGroup: string; classesJson: string; changeReason: string; fixturesJson: string };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; ruleId: null | string; ruleVersion: null | number; ruleStatus: null | string };
  };
  testRule: {
    input: { ruleId: string; ruleVersion: number };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; runId: null | string; testStatus: null | string; rowCount: null | number; durationMs: null | number; testMessage: null | string; rows: { entityType: string; atlasEntityId: number; targetTable: null | string; columnName: null | string; characteristicName: null | string; currentValue: null | string; proposedValue: null | string; violationDescription: null | string; note: null | string; className: null | string; classCode: null | string; profitCenterName: null | string }[] };
  };
  previewRule: {
    input: { ruleId: string; ruleVersion: number };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; ruleId: null | string; ruleVersion: null | number; requestMode: null | string; rowCount: number; checked: number; wouldCreate: number; wouldNeedValue: number; duplicates: number; rejectedBefore: number; blocked: number; cannotRequest: number; errors: number; previewError: null | string; rows: { entityType: string; atlasEntityId: number; targetTable: null | string; columnName: null | string; characteristicName: null | string; currentValue: null | string; proposedValue: null | string; violationDescription: null | string; note: null | string; className: null | string; classCode: null | string; profitCenterName: null | string; targetCode: null | string; wouldBe: null | string; requestRef: null | string; message: null | string }[] };
  };
  publishRule: {
    input: { ruleId: string; ruleVersion: number };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; outcome: null | string };
  };
  retireRule: {
    input: { ruleId: string; changeReason: string };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; ruleVersion: null | number };
  };
  runRulesNow: {
    input: { ruleId: string };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; runId: null | string; rulesRun: number; rulesFailed: number; results: number; requestsCreated: number; requestsSuppressed: number };
  };
  validateChanges: {
    input: { changesJson: string };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number }; findings: { ruleId: string; ruleVersion: null | number; ruleName: null | string; severity: null | string; entityType: null | string; atlasEntityId: null | number; targetTable: null | string; columnName: null | string; characteristicName: null | string; currentValue: null | string; proposedValue: null | string; violationDescription: null | string }[] };
  };
  whoAmI: {
    input: Record<string, never>;
    output: { tokenKind: 'jwt' | 'opaque' | 'missing'; claimNames: string[]; emailClaim: null | string; email: null | string; claims: { [k: string]: string }; tokenCheck: { mode: 'report' | 'enforce'; anchor: 'pinned' | 'request' | 'none'; endpoint: null | string; requestEndpoint: string; pinMatchesRequest: null | false | true; configProblem: null | string; verdict: string; header: null | { alg: null | string; kid: null | string; typ: null | string }; expiresInSec: null | number; lifetimeSec: null | number; jwks: null | { status: null | number; ms: null | number; keyCount: number; kids: string[]; algs: string[]; kinds: string[]; fromCache: boolean; ageSec: number; stale: boolean; error: null | string }; tamper: null | { verdict: string; rejected: boolean } } };
  };
  sqlPing: {
    input: Record<string, never>;
    output: { ok: boolean; step: 'token' | 'connect' | 'identity' | 'transaction' | 'done'; connectedAs: null | string; database: null | string; serverTimeUtc: null | string; connectMs: null | number; queryMs: null | number; totalMs: number; transaction: null | { rowsBefore: null | number; rowsInsideTransaction: null | number; rowsAfterRollback: null | number; rolledBack: boolean }; error: null | { number: null | number; message: string; hint: null | string } };
  };
  storageProbe: {
    input: Record<string, never>;
    output: { ok: boolean; step: 'token' | 'done' | 'create' | 'append' | 'flush' | 'read' | 'delete'; path: string; httpStatus: null | number; readBackMatches: null | false | true; totalMs: number; error: null | string };
  };
  oxygptProbe: {
    input: { mode: string; prompt: string };
    output: { ok: boolean; mode: null | 'dns' | 'models' | 'text' | 'agent'; category: null | 'NOT_REGISTERED' | 'NOT_AUTHENTICATED' | 'NOT_ADMIN' | 'BAD_INPUT' | 'NOT_CONFIGURED' | 'NO_SECRET' | 'IDENTITY_ERROR' | 'DNS' | 'NETWORK' | 'TIMEOUT' | 'TLS' | 'REDIRECT' | 'HTTP_401' | 'HTTP_403' | 'HTTP_429' | 'HTTP_OTHER' | 'BAD_RESPONSE' | 'AGENT_NOT_LISTED' | 'AGENT_NO_TASK' | 'AGENT_WAITING' | 'AGENT_FAILED'; host: string; httpStatus: null | number; route: null | string; totalMs: number; dns: null | { addressCount: number; scope: 'PRIVATE' | 'PUBLIC' | 'MIXED' }; models: null | { count: number; ids: string[]; configuredListed: null | false | true }; reply: null | { text: string; truncated: boolean; model: null | string; promptTokens: null | number; completionTokens: null | number }; agent: null | { steps: { step: 'create' | 'delete' | 'models' | 'settings' | 'start' | 'poll' | 'collect'; ok: boolean; httpStatus: null | number; ms: number; count: number }[]; polls: number; config: null | { tools: number; skills: number; filters: number; features: string[]; terminal: boolean; systemPrompt: boolean; approvalMode: null | string }; toolCalls: null | { count: number; names: string[] }; chatDeleted: null | false | true; chatId: null | string }; errorCode: null | string; error: null | string };
  };
  getFieldLocations: {
    input: { part: string; bu: string; subAsset: string; all: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { locations: { code: string; label: string; atlasFlocId: null | number; primaryFlocClass: null | string; heaterCount: number; }[]; };
  };
  getNearestLocations: {
    input: { part: string; latitude: number; longitude: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { locations: { buCode: null | string; subAssetCode: null | string; latitude: null | number; longitude: null | number; distanceMiles: null | number; code: string; label: string; atlasFlocId: null | number; primaryFlocClass: null | string; heaterCount: number; }[]; };
  };
  getFieldEquipment: {
    input: { atlasFlocId: number; all: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { equipment: { atlasEquipmentId: number; equipmentNumber: null | string; equipmentTagNumber: null | string; equipmentDescription: null | string; primaryEquipClass: null | string; manufacturer: null | string; functionalLocation: null | string; atlasFlocId: null | number; inHeaterPopulation: boolean; verificationPct: null | number; }[]; };
  };
  getFieldForm: {
    input: { atlasEquipmentId: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { equipment: null | { atlasEquipmentId: number; equipmentNumber: null | string; equipmentTagNumber: null | string; equipmentDescription: null | string; functionalLocation: null | string; atlasFlocId: null | number; primaryEquipClass: null | string; primaryFlocClass: null | string; inHeaterPopulation: boolean; verificationPct: null | number; canSubmit: boolean; blockedReason: null | string; }; fields: { fieldCode: string; formLabel: string; formSection: string; entityType: string; dataType: string; maxLength: null | number; unit: null | string; allowsDoesNotExist: boolean; listKind: string; currentValue: null | string; currentLabel: null | string; isOffered: boolean; openRequestRef: null | string; displayOrder: number; }[]; };
  };
  getFieldFormLists: {
    input: Record<string, never>;
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { values: { listKind: string; code: string; label: string; }[]; };
  };
  submitFieldVisit: {
    input: { submissionId: string; atlasEquipmentId: number; onSite: string; searchMode: string; businessUnit: string; subAsset: string; facility: string; well: string; finalParentAtlasFlocId: number; latitude: string; longitude: string; deviceEntryUtc: string; marksJson: string; valuesJson: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { visit: null | { submissionId: string; atlasEquipmentId: null | number; equipmentNumber: null | string; equipmentTagNumber: null | string; equipmentDescription: null | string; onSite: null | string; searchMode: null | string; finalParentLocation: null | string; businessUnit: null | string; subAsset: null | string; facility: null | string; well: null | string; submittedBy: null | string; submittedAtUtc: null | string; markedVerified: number; markedCorrection: number; markedNotVerified: number; valuesEntered: number; requestsCreated: number; requestsLinked: number; }; rows: { fieldCode: string; formLabel: null | string; formSection: null | string; mark: string; valueShown: null | string; observedValue: null | string; requestId: null | number; requestRef: null | string; requestOutcome: null | string; requestStatus: null | string; }[]; photos: { fileId: number; photoSlot: null | string; fileName: string; contentType: string; sizeBytes: number; capturedAtUtc: null | string; uploadedAtUtc: null | string; uploadedBy: null | string; submissionId: null | string; }[]; };
  };
  getFieldSubmission: {
    input: { submissionId: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { visit: null | { submissionId: string; atlasEquipmentId: null | number; equipmentNumber: null | string; equipmentTagNumber: null | string; equipmentDescription: null | string; onSite: null | string; searchMode: null | string; finalParentLocation: null | string; businessUnit: null | string; subAsset: null | string; facility: null | string; well: null | string; submittedBy: null | string; submittedAtUtc: null | string; markedVerified: number; markedCorrection: number; markedNotVerified: number; valuesEntered: number; requestsCreated: number; requestsLinked: number; }; rows: { fieldCode: string; formLabel: null | string; formSection: null | string; mark: string; valueShown: null | string; observedValue: null | string; requestId: null | number; requestRef: null | string; requestOutcome: null | string; requestStatus: null | string; }[]; photos: { fileId: number; photoSlot: null | string; fileName: string; contentType: string; sizeBytes: number; capturedAtUtc: null | string; uploadedAtUtc: null | string; uploadedBy: null | string; submissionId: null | string; }[]; };
  };
  getEquipmentVerification: {
    input: { atlasEquipmentId: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { keyFieldsTotal: number; keyFieldsVerified: number; verificationPct: number; lastVerifiedAtUtc: null | string; visits: number; lastVisitAtUtc: null | string; fields: { fieldCode: string; formLabel: string; mark: null | string; verifiedAtUtc: null | string; verifiedBy: null | string; requestRef: null | string; requestStatus: null | string; isCounted: boolean; }[]; };
  };
  listPhotos: {
    input: { atlasEquipmentId: number; requestId: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { photos: { fileId: number; photoSlot: null | string; fileName: string; contentType: string; sizeBytes: number; capturedAtUtc: null | string; uploadedAtUtc: null | string; uploadedBy: null | string; submissionId: null | string; }[]; };
  };
  uploadPhoto: {
    input: { submissionId: string; photoSlot: string; fileName: string; contentType: string; dataBase64: string; capturedAtUtc: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { fileId: null | number; photoSlot: null | string; sizeBytes: null | number; };
  };
  getPhoto: {
    input: { fileId: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { fileId: null | number; fileName: null | string; contentType: null | string; dataBase64: null | string; };
  };
  searchParentFloc: {
    input: { q: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { flocs: { atlasFlocId: number; functionalLocation: string; description: null | string; primaryFlocClass: null | string; profitCenterName: null | string; equipmentCount: number; }[]; };
  };
  getNewRecordForm: {
    input: { parentAtlasFlocId: number; equipClass: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { parent: null | { atlasFlocId: number; functionalLocation: string; description: null | string; profitCenterName: null | string; primaryFlocClass: null | string; inSap: boolean; }; fields: { fieldCode: string; section: string; label: string; dataType: string; maxLength: null | number; decimals: null | number; unit: null | string; listKind: string; domainName: null | string; parentFieldCode: null | string; isRequiredSubmit: boolean; isRequiredFinal: boolean; prefillSource: null | string; prefillValue: null | string; displayOrder: number; }[]; lists: { listKind: string; domainName: null | string; parentCode: string; code: string; label: string; }[]; };
  };
  findNewRecordCandidates: {
    input: { parentAtlasFlocId: number; pidTag: string; techId: string; serial: string; includeAtFloc: number; excludeRequestId: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { candidates: { source: string; matchOn: string; isBlocking: boolean; atlasEquipmentId: null | number; equipmentNumber: null | string; equipmentDescription: null | string; equipClass: null | string; equipmentTagNumber: null | string; pidTag: null | string; serialNumber: null | string; functionalLocation: null | string; atlasFlocId: null | number; requestId: null | number; requestRef: null | string; requestStatus: null | string; }[]; };
  };
  submitNewRecord: {
    input: { submissionId: string; parentAtlasFlocId: number; valuesJson: string; reason: string; comment: string; searchMode: string; businessUnit: string; subAsset: string; facility: string; well: string; latitude: string; longitude: string; deviceEntryUtc: string; requestId: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { requestId: null | number; requestRef: null | string; outcome: null | string; responsibleGroup: null | string; accountableGroup: null | string; };
  };
  getNewRecord: {
    input: { requestId: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { header: null | { requestId: number; requestRef: string; requestStatus: string; parentAtlasFlocId: null | number; functionalLocation: null | string; flocDescription: null | string; profitCenterName: null | string; equipClass: null | string; requiredSource: null | string; missingCount: number; canComplete: boolean; atlasEquipmentId: null | number; }; values: { fieldCode: string; section: string; label: string; dataType: string; maxLength: null | number; unit: null | string; listKind: string; domainName: null | string; parentFieldCode: null | string; isRequiredFinal: boolean; prefillSource: null | string; value: null | string; isMissing: boolean; updatedBy: null | string; updatedAtUtc: null | string; }[]; };
  };
  completeNewRecord: {
    input: { requestId: number; valuesJson: string; expectedStatus: string; comment: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { changedCount: number; missingCount: number; };
  };
  getNewFieldForm: {
    input: { objectType: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { classes: { classCode: string; classDescription: null | string; }[]; };
  };
  checkNewFieldName: {
    input: { name: string; excludeRequestId: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { matches: { source: string; matchKind: string; isBlocking: boolean; name: string; description: null | string; className: null | string; classCount: null | number; requestId: null | number; requestRef: null | string; requestStatus: null | string; }[]; };
  };
  submitNewField: {
    input: { objectType: string; proposedName: string; description: string; dataType: string; inputType: string; unit: string; requirement: string; justification: string; notes: string; sampleData: string; classesJson: string; valuesJson: string; requestId: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { requestId: null | number; requestRef: null | string; outcome: null | string; };
  };
  getNewField: {
    input: { requestId: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { header: null | { requestId: number; requestRef: string; requestStatus: string; objectType: string; fieldKind: string; proposedName: string; description: string; dataType: string; inputType: string; unit: null | string; requirement: string; justification: string; notes: null | string; sampleData: null | string; requestedBy: null | string; requestedAtUtc: null | string; canResend: boolean; isSentToGovernance: boolean; }; classes: { classCode: string; classDescription: null | string; inList: boolean; }[]; values: string[]; };
  };
  getHomeSummary: {
    input: Record<string, never>;
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { myWork: null | { responsible: number; accountable: number; returned: number; mine: number; }; summary: null | { awaitingExport: number; populationCode: string; heaterCount: number; rulesInForce: number; heatersAttention: number; heatersClean: null | number; openViolations: number; openErrors: number; openWarnings: number; verifiedAvgPct: null | number; heatersVisited: number; lastRunStatus: null | string; lastRunAtUtc: null | string; lastRunResultCount: null | number; openRequests: number; openResponsible: number; openAccountable: number; openReturned: number; openOver7Days: number; cycleCount: number; cycleAvgDays: null | number; cycleWithin7Pct: null | number; }; };
  };
  getExportBatches: {
    input: Record<string, never>;
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { batches: { batchId: number; templateName: string; templateVersion: null | string; generatedAtUtc: null | string; generatedBy: string; status: string; lineCount: number; heldCount: number; winshuttleRunAtUtc: null | string; recordsUploaded: null | number; errorCount: null | number; hasFile: boolean; }[]; batchCount: number; pendingCount: number; };
  };
  getExportLines: {
    input: { batchId: number; lineStatus: string; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { lines: { lineId: number; sheetName: string; excelRow: null | number; sapKey: null | string; columnName: null | string; className: null | string; characteristic: null | string; exportedValue: null | string; changeRequestId: number; requestRef: null | string; winshuttleResult: null | string; validateLog: null | string; lineStatus: string; }[]; };
  };
  getExportPending: {
    input: Record<string, never>;
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { pending: { changeRequestId: number; requestRef: null | string; entityType: string; atlasEntityId: null | number; changeAction: string; target: null | string; approvedValue: null | string; approvedAtUtc: null | string; appliedAtUtc: null | string; heldReason: null | string; }[]; };
  };
  getEvolveFile: {
    input: { batchId: number; };
    output: { ok: boolean; status: string; error: null | string; errorCode: null | number; userId: null | string; timing: { connectMs: number; queryMs: number; totalMs: number; }; } & { batchId: null | number; fileName: null | string; contentType: null | string; dataBase64: null | string; };
  };
};
