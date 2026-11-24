/**
 * What the S-5 request dialog and the "Requests on this equipment" list call (APP-4; MIG-3 on the version-2 contract).
 *
 * All three are functions of the request path (D-17: the connector cannot read views, and "what may this person request
 * on this object" depends on who is asking). Each answers with the common envelope (`lib/act-answer.ts`), so a refusal
 * or failure comes back as text and `unwrapAct` turns it into an exception carrying the function's own words. The row
 * types are the functions' own output types: a change to an answer shows up here as a compile error.
 *
 * Since MIG-3 a request names a TARGET of an object (03 section 4.2, D-30): the dialog offers the targets the server lists
 * for that one object (`getRequestFormOptions`) and sends back the chosen target code; the browser never names a table.
 */
import type { AppFunctionsSchema } from '@rayfin-app/functions/types';

import { unwrapAct } from '@/lib/act-answer';
import { getRayfinClient } from '@/lib/rayfin-client';

type FormOptionsAnswer = AppFunctionsSchema['getRequestFormOptions']['output'];
type EquipmentRequestsAnswer = AppFunctionsSchema['getEquipmentRequests']['output'];

export type CreateArguments = AppFunctionsSchema['createChangeRequest']['input'];
export type CreateAnswer = AppFunctionsSchema['createChangeRequest']['output'];
export type TargetOption = FormOptionsAnswer['targets'][number];
export type TargetValue = FormOptionsAnswer['values'][number];
export type RelatedRequestRow = EquipmentRequestsAnswer['rows'][number];

export type EntityType = 'EQUIPMENT' | 'FLOC';

/** One object a request is about: an equipment or a functional location, by its ATLAS id. */
export interface EntityRef {
  entityType: EntityType;
  atlasEntityId: number;
}

/** What the request form needs to know about the signed-in person and the object. */
export interface FormOptions {
  /** True when the person is registered and a role of theirs allows submitting requests. */
  canSubmit: boolean;
  isAdmin: boolean;
  /** Every target the person may pick on this object, with its current value and whether it is blocked for them. */
  targets: TargetOption[];
  /** The drop-down values, by target code. */
  values: TargetValue[];
}

export interface EquipmentRequests {
  /** How many requests there are in all; `rows` holds the newest 100. */
  totalCount: number;
  rows: RelatedRequestRow[];
}

export async function fetchFormOptions(entity: EntityRef): Promise<FormOptions> {
  const answer = unwrapAct(await (await getRayfinClient()).functions.getRequestFormOptions.invoke(entity));
  return { canSubmit: answer.canSubmit, isAdmin: answer.isAdmin, targets: answer.targets, values: answer.values };
}

/** Creates the request. Resolves with the answer (its `outcome` says created, duplicate or blocked); rejects on a refusal. */
export async function submitChangeRequest(args: CreateArguments): Promise<CreateAnswer> {
  return unwrapAct(await (await getRayfinClient()).functions.createChangeRequest.invoke(args));
}

/** One finding of the advisory rule check (MIG-7, D-38): what a published rule would say about the change. */
export type RuleFinding = AppFunctionsSchema['validateChanges']['output']['findings'][number];

/** The advisory rule check of the submit step (validateChanges). Never blocks: the caller submits whatever it answers. */
export async function checkAgainstRules(changesJson: string): Promise<RuleFinding[]> {
  return unwrapAct(await (await getRayfinClient()).functions.validateChanges.invoke({ changesJson })).findings;
}

export async function fetchEquipmentRequests(entity: EntityRef): Promise<EquipmentRequests> {
  const answer = unwrapAct(await (await getRayfinClient()).functions.getEquipmentRequests.invoke(entity));
  return { totalCount: answer.totalCount, rows: answer.rows };
}
