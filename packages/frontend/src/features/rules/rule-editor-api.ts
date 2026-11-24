/**
 * The rule editor's calls (S-9, MIG-7 / APP-6): save a draft, test it, preview it, publish, retire, run the rules now, and
 * the advisory rule check of the request dialog. Every rule about who may do what lives in the procedures behind them
 * (FINAL_PLAN_2.0/03 section 4.5); a refusal comes back as an `ActError` carrying the server's sentence.
 */
import type { AppFunctionsSchema } from '@rayfin-app/functions/types';

import { unwrapAct } from '@/lib/act-answer';
import { getRayfinClient } from '@/lib/rayfin-client';

export type DraftArguments = AppFunctionsSchema['saveRuleDraft']['input'];
export type SavedDraft = AppFunctionsSchema['saveRuleDraft']['output'];
export type TestAnswer = AppFunctionsSchema['testRule']['output'];
export type TestRow = TestAnswer['rows'][number];
export type PreviewAnswer = AppFunctionsSchema['previewRule']['output'];
export type PreviewRow = PreviewAnswer['rows'][number];
export type PublishAnswer = AppFunctionsSchema['publishRule']['output'];
export type RetireAnswer = AppFunctionsSchema['retireRule']['output'];
export type RunAnswer = AppFunctionsSchema['runRulesNow']['output'];
export type ValidateAnswer = AppFunctionsSchema['validateChanges']['output'];
export type ValidationFinding = ValidateAnswer['findings'][number];

export async function saveRuleDraft(args: DraftArguments): Promise<SavedDraft> {
  return unwrapAct(await (await getRayfinClient()).functions.saveRuleDraft.invoke(args));
}

export async function testRule(ruleId: string, ruleVersion: number): Promise<TestAnswer> {
  return unwrapAct(await (await getRayfinClient()).functions.testRule.invoke({ ruleId, ruleVersion }));
}

export async function previewRule(ruleId: string, ruleVersion: number): Promise<PreviewAnswer> {
  return unwrapAct(await (await getRayfinClient()).functions.previewRule.invoke({ ruleId, ruleVersion }));
}

export async function publishRule(ruleId: string, ruleVersion: number): Promise<PublishAnswer> {
  return unwrapAct(await (await getRayfinClient()).functions.publishRule.invoke({ ruleId, ruleVersion }));
}

export async function retireRule(ruleId: string, changeReason: string): Promise<RetireAnswer> {
  return unwrapAct(await (await getRayfinClient()).functions.retireRule.invoke({ ruleId, changeReason }));
}

/** ruleId '' = every rule in force (admin). */
export async function runRulesNow(ruleId = ''): Promise<RunAnswer> {
  return unwrapAct(await (await getRayfinClient()).functions.runRulesNow.invoke({ ruleId }));
}

/** The advisory check of the submit dialog (D-38): what the published rules would say. Never blocks a request. */
export async function validateChanges(changesJson: string): Promise<ValidationFinding[]> {
  return unwrapAct(await (await getRayfinClient()).functions.validateChanges.invoke({ changesJson })).findings;
}
