import {
  AudienceType,
  UserDataFunctions,
  type RayfinContext,
} from '@microsoft/fabric-user-data-functions';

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
  runSimulateGoldEvent,
  type GoldStatusResult,
  type RefreshGoldStatusResult,
  type RetryApplyResult,
  type SimulateGoldEventResult,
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
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<ResubmitRequestResult> =>
    runResubmitRequest({ requestId, newValue, comment }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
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

// APP-0 spikes. Removed in APP-10 together with the `#/spikes` page.

// MIG-4 (moved from MIG-3 item 5): the "Simulate SAP event" card writes one gold event into the dev mirror. Admin and
// mirror only (app.usp_gold_simulate_event checks both).
udf.func(
  'simulateGoldEvent',
  async (
    requestId: number,
    eventType: string,
    sapValue: string,
    ctx: RayfinContext<Record<string, any>, AudienceType.Sql>
  ): Promise<SimulateGoldEventResult> =>
    runSimulateGoldEvent({ requestId, eventType, sapValue }, await trustedAccessToken(ctx), () => ctx.Tokens.Sql),
  []
);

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
