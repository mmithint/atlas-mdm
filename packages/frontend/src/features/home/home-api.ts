/**
 * Home's one call (APP-8; PLAN_3.0/11 section 6; D-136): `getHomeSummary` runs app.usp_home_summary, where every figure
 * is defined. `unwrapAct` turns a refused or failed answer into an exception carrying the server's own sentence.
 */
import type { AppFunctionsSchema } from '@rayfin-app/functions/types';

import { unwrapAct } from '@/lib/act-answer';
import { getRayfinClient } from '@/lib/rayfin-client';

export type HomeAnswer = AppFunctionsSchema['getHomeSummary']['output'];
export type HomeMyWork = NonNullable<HomeAnswer['myWork']>;
export type HomeSummary = NonNullable<HomeAnswer['summary']>;

export const loadHomeSummary = async (): Promise<HomeAnswer> =>
  unwrapAct(await (await getRayfinClient()).functions.getHomeSummary.invoke());
