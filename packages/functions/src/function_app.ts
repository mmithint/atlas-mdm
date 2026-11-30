import {
  AudienceType,
  UserDataFunctions,
  type RayfinContext,
} from '@microsoft/fabric-user-data-functions';

import {
  runAdminAssignments,
  runAdminAudit,
  runAdminGroups,
  runAdminPeople,
  runAdminReference,
  runAdminRoles,
  runAdminRoutes,
  runDecideAccessRequest,
  runMyAccessRequest,
  runMySearchColumns,
  runRequestAccess,
  runRoleSearchColumns,
  runSaveAdminPerson,
  runSaveRole,
  runSaveRoleAssignment,
  runSaveRoleSearchColumns,
  runSaveRoute,
  runSetGroupMembership,
  type AdminAssignmentsResult,
  type AdminAuditResult,
  type AdminGroupsResult,
  type AdminPeopleResult,
  type AdminReferenceResult,
  type AdminRolesResult,
  type AdminRoutesResult,
  type AdminSaveResult,
  type MyAccessRequestResult,
  type MySearchColumnsResult,
  type RequestAccessResult,
  type RoleSearchColumnsResult,
} from './admin.js';
import {
  runEquipmentVerification,
  runFieldEquipment,
  runFieldForm,
  runFieldFormLists,
  runFieldLocations,
  runFieldSubmission,
  runGetPhoto,
  runListPhotos,
  runNearestLocations,
  runSubmitFieldVisit,
  runUploadPhoto,
  type EquipmentVerificationResult,
  type FieldEquipmentResult,
  type FieldFormListsResult,
  type FieldFormResult,
  type FieldLocationsResult,
  type FieldVisitResult,
  type GetPhotoResult,
  type NearestLocationsResult,
  type PhotoListResult,
  type UploadPhotoResult,
} from './field.js';
import {
  runCompleteNewRecord,
  runNewRecord,
  runNewRecordCandidates,
  runNewRecordForm,
  runSearchParentFloc,
  runSubmitNewRecord,
  type CompleteNewRecordResult,
  type NewRecordCandidatesResult,
  type NewRecordFormResult,
  type NewRecordResult,
  type ParentSearchResult,
  type SubmitNewRecordResult,
} from './new-record.js';
import {
  runNewField,
  runNewFieldForm,
  runNewFieldMatches,
  runSubmitNewField,
  type NewFieldFormResult,
  type NewFieldMatchesResult,
  type NewFieldResult,
  type SubmitNewFieldResult,
} from './new-field.js';
import { runHomeSummary, type HomeSummaryResult } from './home.js';
import {
  runEvolveFile,
  runExportBatches,
  runExportLines,
  runExportPending,
  type EvolveFileResult,
  type ExportBatchesResult,
  type ExportLinesResult,
  type ExportPendingResult,
} from './export.js';
import {
  runEquipmentDetail,
  runEquipmentSearch,
  runFlocDetail,
  type EquipmentDetailResult,
  type EquipmentSearchResult,
  type FlocDetailResult,
} from './equipment.js';
import {
  runGoldStatus,
  runRefreshGoldStatus,
  runRetryApply,
  type GoldStatusResult,
  type RefreshGoldStatusResult,
  type RetryApplyResult,
} from './gold.js';
import { runOxygptProbe, SECRET_API_KEY, SECRET_MODEL_ID, type OxygptProbeResult } from './oxygpt.js';
import { loadMyProfile, type MyProfile } from './profile.js';
import {
  runEquipmentRequests,
  runMyNotifications,
  runRequestDetail,
  runRequestFormOptions,
  runRequestQueue,
  type EquipmentRequestsResult,
  type MyNotificationsResult,
  type RequestDetailResult,
  type RequestFormOptionsResult,
  type RequestQueueResult,
} from './request-reads.js';
import {
  runPreviewRule,
  runPublishRule,
  runRetireRule,
  runRulesNow,
  runSaveRuleDraft,
  runTestRule,
  runValidateChanges,
  type PreviewRuleResult,
  type PublishRuleResult,
  type RetireRuleResult,
  type RunRulesNowResult,
  type SaveRuleDraftResult,
  type TestRuleResult,
  type ValidateChangesResult,
} from './rule-editor.js';
import {
  runListRules,
  runRuleDefinition,
  runRuleResults,
  type ListRulesResult,
  type RuleDefinitionResult,
  type RuleResultsResult,
} from './rules.js';
import {
  runBulkApprove,
  runCancelRequest,
  runCreateRequest,
  runDecideRequest,
  runRequestChecks,
  runRequestEvidence,
  runResubmitRequest,
  type BulkApproveResult,
  type CancelRequestResult,
  type CreateRequestResult,
  type DecideRequestResult,
  type RequestChecksResult,
  type RequestEvidenceResult,
  type ResubmitRequestResult,
} from './requests.js';
import {
  sqlPing,
  whoAmI,
  type SqlPingResult,
  type WhoAmIResult,
} from './spikes.js';
import { storageProbe, type StorageProbeResult } from './storage.js';
import { tokenCheckReport, trustedAccessToken } from './tokenverify.js';

const udf = new UserDataFunctions();

// Rayfin's type generation reads each handler inline (an arrow function written
// inside `udf.func`), so handlers stay here and delegate to the modules.
// Every business rule lives in a T-SQL procedure; functions only resolve the
// caller, validate input and call one procedure.
//
// WHO IS CALLING (D-19, 01 section 6.8): a handler that acts for a person passes
// `await trustedAccessToken(ctx)` to its module, never `ctx.accessToken`. That call
// checks the token's signature (tokenverify.ts); a token that fails comes back as
// null and the module answers NOT_AUTHENTICATED. tokenverify.spec.ts fails if a
// handler here skips it.

// APP-2: who is signed in and what may they do. Reads only (profile.ts).
udf.func(
  'getMyProfile',
  async (
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<MyProfile> => loadMyProfile(await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// APP-2, read path C (D-17): the connector cannot read views, so the equipment screens read
// through these two functions. Plain text and number parameters on purpose (the documented
// shape); equipment.ts checks them, the procedures hold the search rules. Reads only.
udf.func(
  'searchEquipment',
  async (
    mode: string,
    searchColumn: string,
    searchText: string,
    facility: string,
    sortColumn: string,
    sortDirection: string,
    offset: number,
    pageSize: number,
    population: string,
    filtersJson: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<EquipmentSearchResult> =>
    runEquipmentSearch(
      { mode, searchColumn, searchText, facility, sortColumn, sortDirection, offset, pageSize, population, filtersJson },
      await trustedAccessToken(ctx),
      () => ctx.Tokens.Sql
    ),
  []
);

udf.func(
  'getEquipmentDetail',
  async (
    atlasEquipmentId: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<EquipmentDetailResult> =>
    runEquipmentDetail(atlasEquipmentId, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// MIG-3: one functional location (the FLOC panel and screen). Reads only.
udf.func(
  'getFlocDetail',
  async (
    atlasFlocId: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<FlocDetailResult> =>
    runFlocDetail(atlasFlocId, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// APP-3, the request write path (FINAL PLAN/01 section 2.2). Plain text and number parameters on purpose;
// requests.ts checks them. No function takes an e-mail address: the caller is identified from the token
// (01 section 6.8) and the procedure receives the e-mail as @actor_email / @requested_by. Every failure
// comes back inside the answer (status, error), never thrown.
udf.func(
  'createChangeRequest',
  async (
    source: string,
    entityType: string,
    atlasEntityId: number,
    targetCode: string,
    oldValue: string,
    newValue: string,
    reason: string,
    comment: string,
    evidenceJson: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<CreateRequestResult> =>
    runCreateRequest(
      { source, entityType, atlasEntityId, targetCode, oldValue, newValue, reason, comment, evidenceJson },
      await trustedAccessToken(ctx),
      () => ctx.Tokens.Sql
    ),
  []
);

udf.func(
  'decideRequest',
  async (
    requestId: number,
    decision: string,
    comment: string,
    expectedStatus: string,
    returnTo: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<DecideRequestResult> =>
    runDecideRequest({ requestId, decision, comment, expectedStatus, returnTo }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func(
  'bulkApprove',
  async (
    requestIds: string,
    comment: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<BulkApproveResult> =>
    runBulkApprove({ requestIds, comment }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func(
  'resubmitRequest',
  async (
    requestId: number,
    newValue: string,
    comment: string,
    reason: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<ResubmitRequestResult> =>
    runResubmitRequest({ requestId, newValue, comment, reason }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func(
  'cancelRequest',
  async (
    requestId: number,
    comment: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<CancelRequestResult> =>
    runCancelRequest({ requestId, comment }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func(
  'getRequestChecks',
  async (
    requestId: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<RequestChecksResult> => runRequestChecks(requestId, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func(
  'getRequestEvidence',
  async (
    requestId: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<RequestEvidenceResult> => runRequestEvidence(requestId, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// APP-4, the request screens' reads (read path C, D-17; request-reads.ts). Reads only. They take the caller from the
// verified token like the writes do, because "my queue", "what may I decide" and "my notifications" depend on who is
// asking; the procedures behind them hold every rule (which request is in which tab, who may decide).
udf.func(
  'getRequestQueue',
  async (
    tab: string,
    profitCenter: string,
    target: string,
    ruleId: string,
    sapStatus: string,
    population: string,
    minAgeHours: number,
    noteOnly: number,
    offset: number,
    pageSize: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<RequestQueueResult> =>
    runRequestQueue(
      { tab, profitCenter, target, ruleId, sapStatus, population, minAgeHours, noteOnly, offset, pageSize },
      await trustedAccessToken(ctx),
      () => ctx.Tokens.Sql
    ),
  []
);

udf.func(
  'getRequestDetail',
  async (
    requestId: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<RequestDetailResult> => runRequestDetail(requestId, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func(
  'getMyNotifications',
  async (
    limit: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<MyNotificationsResult> => runMyNotifications(limit, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func(
  'getRequestFormOptions',
  async (
    entityType: string,
    atlasEntityId: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<RequestFormOptionsResult> =>
    runRequestFormOptions({ entityType, atlasEntityId }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func(
  'getEquipmentRequests',
  async (
    entityType: string,
    atlasEntityId: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<EquipmentRequestsResult> =>
    runEquipmentRequests({ entityType, atlasEntityId }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// MIG-4, gold integration for admins (gold.ts). "Admin only" is checked by each procedure, not here.
// refreshGoldStatus: read the gold sync events now (the nightly pipeline calls the same procedure). 0 = default batch.
udf.func(
  'refreshGoldStatus',
  async (
    maxEvents: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<RefreshGoldStatusResult> => runRefreshGoldStatus(maxEvents, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// retryApply: S-3 "Retry apply" for an APPROVED request whose apply failed or was deferred.
udf.func(
  'retryApply',
  async (
    requestId: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<RetryApplyResult> => runRetryApply(requestId, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// getGoldStatus: watermarks, last build runs, which copy of gold the first-level views read. Reads only.
udf.func(
  'getGoldStatus',
  async (
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<GoldStatusResult> => runGoldStatus(await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// APP-5, the rule reads behind S-9 (rules.ts). Reads only; every signed-in person may read the rules and their SQL
// (POC-APP-15). Until gate G3 they come from the dev mirror (FINAL_PLAN_2.0/03 section 3.4).
udf.func(
  'listRules',
  async (
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<ListRulesResult> => runListRules(await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// One rule version with its SQL; ruleVersion 0 = the version in force (else the highest).
udf.func(
  'getRuleDefinition',
  async (
    ruleId: string,
    ruleVersion: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<RuleDefinitionResult> => runRuleDefinition(ruleId, ruleVersion, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// What one run of a rule found, a page at a time. runId as text ('' = the latest successful run); population ALL or
// POV_HEATER.
udf.func(
  'getRuleResults',
  async (
    ruleId: string,
    runId: string,
    population: string,
    offset: number,
    pageSize: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<RuleResultsResult> =>
    runRuleResults({ ruleId, runId, population, offset, pageSize }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// MIG-7 / APP-6, the rule editor and the rule runs (rule-editor.ts). Who may do what is decided by the procedures
// (app.fn_rule_rights; FINAL_PLAN_2.0/03 section 4.5). Until gate G3 they call the rules stand-in on the dev mirror.
udf.func(
  'saveRuleDraft',
  async (
    isNew: number,
    ruleId: string,
    ruleName: string,
    description: string,
    entityType: string,
    severity: string,
    requestMode: string,
    queryText: string,
    ownerGroup: string,
    resolutionGroup: string,
    classesJson: string,
    changeReason: string,
    fixturesJson: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<SaveRuleDraftResult> =>
    runSaveRuleDraft(
      { isNew, ruleId, ruleName, description, entityType, severity, requestMode, queryText, ownerGroup, resolutionGroup, classesJson, changeReason, fixturesJson },
      await trustedAccessToken(ctx),
      () => ctx.Tokens.Sql
    ),
  []
);

udf.func(
  'testRule',
  async (
    ruleId: string,
    ruleVersion: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<TestRuleResult> => runTestRule(ruleId, ruleVersion, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// What the version would find and which requests it would create; nothing is stored (POC-APP-16).
udf.func(
  'previewRule',
  async (
    ruleId: string,
    ruleVersion: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<PreviewRuleResult> => runPreviewRule(ruleId, ruleVersion, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func(
  'publishRule',
  async (
    ruleId: string,
    ruleVersion: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<PublishRuleResult> => runPublishRule(ruleId, ruleVersion, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func(
  'retireRule',
  async (
    ruleId: string,
    changeReason: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<RetireRuleResult> => runRetireRule(ruleId, changeReason, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// Admin: a DETECT run now (ruleId '' = every rule in force), then its findings become requests.
udf.func(
  'runRulesNow',
  async (
    ruleId: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<RunRulesNowResult> => runRulesNow(ruleId, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// The advisory rule check of the submit dialog (D-38): never blocks a request.
udf.func(
  'validateChanges',
  async (
    changesJson: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<ValidateChangesResult> => runValidateChanges(changesJson, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// APP-9a Admin (admin.ts; PLAN_3.0/11 section 5). "Admin only", the lock-out guard and the audit log are in the
// procedures (usp_admin_*); every write is one procedure call. Reads only, except the save / set / decide functions.
udf.func('getAdminPeople', async (ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<AdminPeopleResult> => runAdminPeople(await trustedAccessToken(ctx), () => ctx.Tokens.Sql), []);

udf.func(
  'saveAdminPerson',
  async (mode: string, email: string, displayName: string, groupKeys: string, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<AdminSaveResult> =>
    runSaveAdminPerson({ mode, email, displayName, groupKeys }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// identityId 0 = the invited person whose e-mail matches the request.
udf.func(
  'decideAccessRequest',
  async (accessRequestId: number, decision: string, identityId: number, note: string, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<AdminSaveResult> =>
    runDecideAccessRequest({ accessRequestId, decision, identityId, note }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func('getAdminGroups', async (ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<AdminGroupsResult> => runAdminGroups(await trustedAccessToken(ctx), () => ctx.Tokens.Sql), []);

udf.func(
  'setGroupMembership',
  async (groupKey: string, email: string, isMember: number, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<AdminSaveResult> =>
    runSetGroupMembership({ groupKey, email, isMember }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func('getAdminAssignments', async (ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<AdminAssignmentsResult> => runAdminAssignments(await trustedAccessToken(ctx), () => ctx.Tokens.Sql), []);

// assignmentId 0 = a new assignment; profitCenters is a comma list.
udf.func(
  'saveRoleAssignment',
  async (
    mode: string,
    assignmentId: number,
    principalType: string,
    principalKey: string,
    roleName: string,
    scopeType: string,
    profitCenters: string,
    plannerGroup: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<AdminSaveResult> =>
    runSaveRoleAssignment({ mode, assignmentId, principalType, principalKey, roleName, scopeType, profitCenters, plannerGroup }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func('getAdminRoles', async (ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<AdminRolesResult> => runAdminRoles(await trustedAccessToken(ctx), () => ctx.Tokens.Sql), []);

// flags: a comma list of the permission columns that are on (admin.ts ROLE_FLAGS).
udf.func(
  'saveRole',
  async (mode: string, roleName: string, description: string, flags: string, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<AdminSaveResult> =>
    runSaveRole({ mode, roleName, description, flags }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func('getAdminRoutes', async (ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<AdminRoutesResult> => runAdminRoutes(await trustedAccessToken(ctx), () => ctx.Tokens.Sql), []);

// routeId 0 = a new route; classCodes is a comma list.
udf.func(
  'saveRoute',
  async (
    mode: string,
    routeId: number,
    entityType: string,
    requestAction: string,
    fieldOrCharacteristic: string,
    classScope: string,
    classCodes: string,
    responsibleRole: string,
    accountableRole: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<AdminSaveResult> =>
    runSaveRoute(
      { mode, routeId, entityType, requestAction, fieldOrCharacteristic, classScope, classCodes, responsibleRole, accountableRole },
      await trustedAccessToken(ctx), () => ctx.Tokens.Sql
    ),
  []
);

// The data engineer's lists, read-only (ADM-08, ADM-09): area DOMAINS, CLASSES, CLASS_VALUES or FIELD_MAP.
udf.func(
  'getAdminReference',
  async (area: string, domain: string, className: string, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<AdminReferenceResult> =>
    runAdminReference({ area, domain, className }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func('getRoleSearchColumns', async (ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<RoleSearchColumnsResult> => runRoleSearchColumns(await trustedAccessToken(ctx), () => ctx.Tokens.Sql), []);

// columnKeysJson: a JSON array of app.vw_equipment_search column names, in order; [] removes the role's mapping.
udf.func(
  'saveRoleSearchColumns',
  async (roleName: string, columnKeysJson: string, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<AdminSaveResult> =>
    runSaveRoleSearchColumns({ roleName, columnKeysJson }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// SRCH-10: the columns Equipment search opens with for the caller (any registered person).
udf.func('getMySearchColumns', async (ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<MySearchColumnsResult> => runMySearchColumns(await trustedAccessToken(ctx), () => ctx.Tokens.Sql), []);

// ADM-12: the Admin change log, newest first. area '' = every area; fromUtc / toUtc ISO text or ''.
udf.func(
  'getAdminAudit',
  async (area: string, changedBy: string, fromUtc: string, toUtc: string, page: number, pageSize: number, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<AdminAuditResult> =>
    runAdminAudit({ area, changedBy, fromUtc, toUtc, page, pageSize }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// ADM-01 registration: the two functions a signed-in person who is NOT registered may call. The user id comes from the
// verified token; the e-mail and name are what the browser session reports (hints for the admin, never trusted).
udf.func(
  'requestAccess',
  async (reportedEmail: string, reportedName: string, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<RequestAccessResult> =>
    runRequestAccess({ reportedEmail, reportedName }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func('getMyAccessRequest', async (ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<MyAccessRequestResult> => runMyAccessRequest(await trustedAccessToken(ctx), () => ctx.Tokens.Sql), []);

// APP-7a Field view (field.ts; PLAN_3.0/11 section 8). Every rule is in the procedures (usp_field_*, usp_file_*);
// the caller comes from the verified token. Reads only, except submitFieldVisit and uploadPhoto.
// part: BU, SUB_ASSET, FACILITY or WELL; bu / subAsset '' when not needed; all 1 = also places without heaters (D-111).
udf.func(
  'getFieldLocations',
  async (part: string, bu: string, subAsset: string, all: number, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<FieldLocationsResult> =>
    runFieldLocations({ part, bu, subAsset, all }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// The List view of the two geolocation modes (D-109): the nearest facilities or wells, by distance.
udf.func(
  'getNearestLocations',
  async (part: string, latitude: number, longitude: number, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<NearestLocationsResult> =>
    runNearestLocations({ part, latitude, longitude }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func(
  'getFieldEquipment',
  async (atlasFlocId: number, all: number, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<FieldEquipmentResult> =>
    runFieldEquipment({ atlasFlocId, all }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func(
  'getFieldForm',
  async (atlasEquipmentId: number, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<FieldFormResult> =>
    runFieldForm(atlasEquipmentId, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

udf.func('getFieldFormLists', async (ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<FieldFormListsResult> => runFieldFormLists(await trustedAccessToken(ctx), () => ctx.Tokens.Sql), []);

// One visit, all or nothing; the same submissionId again returns the stored visit (a safe retry). latitude, longitude,
// deviceEntryUtc: text, '' when unknown. marksJson / valuesJson: JSON lists (usp_field_verification_submit).
udf.func(
  'submitFieldVisit',
  async (
    submissionId: string,
    atlasEquipmentId: number,
    onSite: string,
    searchMode: string,
    businessUnit: string,
    subAsset: string,
    facility: string,
    well: string,
    finalParentAtlasFlocId: number,
    latitude: string,
    longitude: string,
    deviceEntryUtc: string,
    marksJson: string,
    valuesJson: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<FieldVisitResult> =>
    runSubmitFieldVisit(
      { submissionId, atlasEquipmentId, onSite, searchMode, businessUnit, subAsset, facility, well, finalParentAtlasFlocId, latitude, longitude, deviceEntryUtc, marksJson, valuesJson },
      await trustedAccessToken(ctx),
      () => ctx.Tokens.Sql
    ),
  []
);

// The Summary of one visit again (its sender or an admin).
udf.func(
  'getFieldSubmission',
  async (submissionId: string, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<FieldVisitResult> =>
    runFieldSubmission(submissionId, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// DET-11: the Verification card of Equipment detail.
udf.func(
  'getEquipmentVerification',
  async (atlasEquipmentId: number, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<EquipmentVerificationResult> =>
    runEquipmentVerification(atlasEquipmentId, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// FV-16: the photos of one equipment or of one request (the other id 0).
udf.func(
  'listPhotos',
  async (atlasEquipmentId: number, requestId: number, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<PhotoListResult> =>
    runListPhotos({ atlasEquipmentId, requestId }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// FV-12 (D-110): one photo of a sent visit, already shrunk by the browser, as base64. Written to the lakehouse Files
// area through OneLake (storage token), then registered by app.usp_file_register (SQL token).
udf.func(
  'uploadPhoto',
  async (
    submissionId: string,
    photoSlot: string,
    fileName: string,
    contentType: string,
    dataBase64: string,
    capturedAtUtc: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql | AudienceType.Storage>
  ): Promise<UploadPhotoResult> =>
    runUploadPhoto(
      { submissionId, photoSlot, fileName, contentType, dataBase64, capturedAtUtc },
      await trustedAccessToken(ctx),
      () => ctx.Tokens.Sql,
      () => ctx.Tokens.Storage
    ),
  []
);

// FV-16: one photo back, as base64; the browser never gets a storage URL or token.
udf.func(
  'getPhoto',
  async (fileId: number, ctx: RayfinContext<Record<string, any>, AudienceType.Sql | AudienceType.Storage>): Promise<GetPhotoResult> =>
    runGetPhoto(fileId, await trustedAccessToken(ctx), () => ctx.Tokens.Sql, () => ctx.Tokens.Storage),
  []
);

// APP-7b New heater request (new-record.ts; PLAN_3.0/11 section 9). Every rule is in the procedures (usp_new_record_*,
// fn_new_record_*); the caller comes from the verified token. Writes: submitNewRecord and completeNewRecord. Photos use
// uploadPhoto with the form's visit id (D-120).
// NEW-01: the desktop parent FLOC picker (at least 2 characters of the code or description).
udf.func(
  'searchParentFloc',
  async (q: string, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<ParentSearchResult> =>
    runSearchParentFloc(q, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// The form: the parent FLOC (0 = none yet), the fields with their pre-fill, the lists. equipClass '' = none yet.
udf.func(
  'getNewRecordForm',
  async (parentAtlasFlocId: number, equipClass: string, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<NewRecordFormResult> =>
    runNewRecordForm({ parentAtlasFlocId, equipClass }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// NEW-02 "Is it one of these?": gold equipment and open new heater requests matching the tags typed ('' = not typed).
udf.func(
  'findNewRecordCandidates',
  async (
    parentAtlasFlocId: number,
    pidTag: string,
    techId: string,
    serial: string,
    includeAtFloc: number,
    excludeRequestId: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<NewRecordCandidatesResult> =>
    runNewRecordCandidates({ parentAtlasFlocId, pidTag, techId, serial, includeAtFloc, excludeRequestId }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// NEW-06: submit (requestId 0), or send a returned one again (D-118). valuesJson: [{"field_code","value"}]. The same
// submissionId again returns the request already made (a safe retry). Field facts '' on the desktop.
udf.func(
  'submitNewRecord',
  async (
    submissionId: string,
    parentAtlasFlocId: number,
    valuesJson: string,
    reason: string,
    comment: string,
    searchMode: string,
    businessUnit: string,
    subAsset: string,
    facility: string,
    well: string,
    latitude: string,
    longitude: string,
    deviceEntryUtc: string,
    requestId: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<SubmitNewRecordResult> =>
    runSubmitNewRecord(
      { submissionId, parentAtlasFlocId, valuesJson, reason, comment, searchMode, businessUnit, subAsset, facility, well, latitude, longitude, deviceEntryUtc, requestId },
      await trustedAccessToken(ctx),
      () => ctx.Tokens.Sql
    ),
  []
);

// NEW-07: the proposed record and "Details for SAP" of one new heater request, with what the caller may do.
udf.func(
  'getNewRecord',
  async (requestId: number, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<NewRecordResult> =>
    runNewRecord(requestId, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// NEW-05, D-119: an approver fills or corrects "Details for SAP" (a blank value clears it).
udf.func(
  'completeNewRecord',
  async (
    requestId: number,
    valuesJson: string,
    expectedStatus: string,
    comment: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<CompleteNewRecordResult> =>
    runCompleteNewRecord({ requestId, valuesJson, expectedStatus, comment }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// APP-12 New field request (new-field.ts; PLAN_3.0/11 section 7). Every rule is in the procedures
// (usp_characteristic_request_*, fn_characteristic_*); the caller comes from the verified token. Write: submitNewField.
// Decisions use decideRequest like every request; only admins may (50146, D-126).
// NFR-01, D-124: SAP's class list for EQUIPMENT (class type 002) or FLOC (003).
udf.func(
  'getNewFieldForm',
  async (objectType: string, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<NewFieldFormResult> =>
    runNewFieldForm(objectType, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// NFR-02, D-127: "does it already exist?" while typing. excludeRequestId: the returned request being corrected (0 = none).
udf.func(
  'checkNewFieldName',
  async (name: string, excludeRequestId: number, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<NewFieldMatchesResult> =>
    runNewFieldMatches({ name, excludeRequestId }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// NFR-03, D-125: submit, or send a returned one again (requestId > 0). Lists are JSON lists of texts.
udf.func(
  'submitNewField',
  async (
    objectType: string,
    proposedName: string,
    description: string,
    dataType: string,
    inputType: string,
    unit: string,
    requirement: string,
    justification: string,
    notes: string,
    sampleData: string,
    classesJson: string,
    valuesJson: string,
    requestId: number,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<SubmitNewFieldResult> =>
    runSubmitNewField(
      { objectType, proposedName, description, dataType, inputType, unit, requirement, justification, notes, sampleData, classesJson, valuesJson, requestId },
      await trustedAccessToken(ctx),
      () => ctx.Tokens.Sql
    ),
  []
);

// NFR-05: the proposed definition of one new field request, and whether the caller may correct and send it again.
udf.func(
  'getNewField',
  async (requestId: number, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<NewFieldResult> =>
    runNewField(requestId, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// APP-8 Home (home.ts; PLAN_3.0/11 section 6; D-130 to D-136). One read: the caller's My work counts and the figures that
// are the same for everyone. Every figure is defined in app.usp_home_summary.
udf.func(
  'getHomeSummary',
  async (ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<HomeSummaryResult> =>
    runHomeSummary(await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// APP-9b EVOLVE export (export.ts; PLAN_3.0/11 section 10; D-137 to D-140). Admins only, decided in app.usp_export_*.
// Reads the data engineer's evolve.* and gold.applied_change through the first-level views; writes nothing.
// EXP-01, EXP-06: the batches, newest first, and the counts.
udf.func(
  'getExportBatches',
  async (ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<ExportBatchesResult> =>
    runExportBatches(await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// EXP-03, EXP-04: the lines of one batch; lineStatus '' = all, else EXPORTED, HELD, POSTED or REJECTED.
udf.func(
  'getExportLines',
  async (batchId: number, lineStatus: string, ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<ExportLinesResult> =>
    runExportLines(batchId, lineStatus, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// EXP-05: approved changes in gold waiting for a file (PendingSAP).
udf.func(
  'getExportPending',
  async (ctx: RayfinContext<Record<string, any>, AudienceType.Sql>): Promise<ExportPendingResult> =>
    runExportPending(await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

// EXP-02 (D-138): the batch's file from ATLAS_LH Files/evolve/ through OneLake, as base64; read only.
udf.func(
  'getEvolveFile',
  async (batchId: number, ctx: RayfinContext<Record<string, any>, AudienceType.Sql | AudienceType.Storage>): Promise<EvolveFileResult> =>
    runEvolveFile(batchId, await trustedAccessToken(ctx), () => ctx.Tokens.Sql, () => ctx.Tokens.Storage),
  []
);

// APP-0 spikes. Removed in APP-10 together with the `#/spikes` page.

// S1: which claims does the invocation token carry? (Q-495)
// S8: does the token's signature verify against the Rayfin service's published keys? (`tokenCheck` in the answer)
// This spike reads the raw token on purpose, to show what the platform sends; no other handler may.
udf.func(
  'whoAmI',
  async (ctx: RayfinContext): Promise<WhoAmIResult> => whoAmI(ctx.accessToken, await tokenCheckReport(ctx)),
  []
);

// S2: can a function reach the ATLAS database as the app identity?
udf.func(
  'sqlPing',
  async (
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<SqlPingResult> => sqlPing(() => ctx.Tokens.Sql),
  []
);

// S4: can a function write a file to the lakehouse Files area through OneLake as the
// app identity? (Rayfin's own storage is not enabled in the Fabric service; see storage.ts.)
udf.func(
  'storageProbe',
  async (
    ctx: RayfinContext<Record<string, any>, AudienceType.Storage>
  ): Promise<StorageProbeResult> => storageProbe(() => ctx.Tokens.Storage),
  []
);

// S5: can a deployed function reach OxyGPT (the client's AI service) and get an answer? Admin only: it spends a shared
// key and, in `text` and `agent` mode, forwards free text (oxygpt.ts, oxygpt-agent.ts). The key is the secret OXY_GPT_API_KEY and the agent's ID is
// OXYGPT_AGENT_MODEL_ID, the names the project team gave them in Fabric. They are read by name: `ctx.Secrets` is typed
// only for names that `npx rayfin secret set` has put in secrets.generated.ts (nothing there yet), and it resolves a
// name from the delivered secret bag first and from the environment second, so both ways of setting a value work.
// A missing value is reported as NO_SECRET or NOT_CONFIGURED, not thrown.
udf.func(
  'oxygptProbe',
  async (
    mode: string,
    prompt: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<OxygptProbeResult> =>
    runOxygptProbe(
      { mode, prompt },
      await trustedAccessToken(ctx),
      () => ctx.Tokens.Sql,
      () => (ctx.Secrets as Readonly<Record<string, string>>)[SECRET_API_KEY] ?? '',
      () => (ctx.Secrets as Readonly<Record<string, string>>)[SECRET_MODEL_ID] ?? ''
    ),
  []
);
