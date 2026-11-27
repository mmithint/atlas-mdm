/**
 * The rule screens' calls (S-9, APP-5). Reads only: `listRules`, `getRuleDefinition`, `getRuleResults` (read path C,
 * D-17; the SQL text is too long for the connector). Every rule about rules lives in the procedures behind them.
 *
 * The functions answer with an envelope and carry their failures inside it (the platform hides the message of a
 * thrown error), so each call goes through `unwrapAct`.
 */
import type { AppFunctionsSchema } from '@rayfin-app/functions/types';

import { ActError, unwrapAct } from '@/lib/act-answer';
import { getRayfinClient } from '@/lib/rayfin-client';

export type RulesList = AppFunctionsSchema['listRules']['output'];
export type CatalogRule = RulesList['rules'][number];
export type RuleDefinition = AppFunctionsSchema['getRuleDefinition']['output'];
export type RuleVersion = NonNullable<RuleDefinition['version']>;
export type RuleVersionSummary = RuleDefinition['versions'][number];
export type RuleRun = RuleDefinition['runs'][number];
export type RuleResults = AppFunctionsSchema['getRuleResults']['output'];
export type RuleResultRow = RuleResults['rows'][number];

/** The procedures' refusals for a rule or version that does not exist (app.usp_rule_get). */
const NO_SUCH_RULE = 50260;
const NO_SUCH_VERSION = 50261;

/** The catalogue, and where the rules come from (DEV = the app's stand-in engine over the seed, until his engine lands). */
export async function fetchRules(): Promise<RulesList> {
  return unwrapAct(await (await getRayfinClient()).functions.listRules.invoke());
}

/** One version with its SQL (0 = the version in force); null when there is no such rule or version. */
export async function fetchRuleDefinition(ruleId: string, ruleVersion = 0): Promise<RuleDefinition | null> {
  try {
    const answer = unwrapAct(await (await getRayfinClient()).functions.getRuleDefinition.invoke({ ruleId, ruleVersion }));
    return answer.found ? answer : null;
  } catch (failure) {
    if (failure instanceof ActError && (failure.errorCode === NO_SUCH_RULE || failure.errorCode === NO_SUCH_VERSION)) return null;
    throw failure;
  }
}

export interface ResultsQuery {
  /** Empty = the latest successful run. */
  runId: string;
  population: 'ALL' | 'POV_HEATER';
  offset: number;
  pageSize: number;
}

/** What one run of the rule found, one page. */
export async function fetchRuleResults(ruleId: string, q: ResultsQuery): Promise<RuleResults> {
  return unwrapAct(
    await (await getRayfinClient()).functions.getRuleResults.invoke({ ruleId, runId: q.runId, population: q.population, offset: q.offset, pageSize: q.pageSize })
  );
}
