/**
 * The New field request's calls (APP-12; PLAN_3.0/11 section 7). Each is one function (packages/functions/src/new-field.ts),
 * which runs one procedure; every rule is decided there. `unwrapAct` turns a refused or failed answer into an exception
 * carrying the server's own sentence. Approving, rejecting and returning use the request page's decision panel.
 */
import type { AppFunctionsSchema } from '@rayfin-app/functions/types';

import { unwrapAct } from '@/lib/act-answer';
import { getRayfinClient } from '@/lib/rayfin-client';

type Out<K extends keyof AppFunctionsSchema> = AppFunctionsSchema[K]['output'];
type In<K extends keyof AppFunctionsSchema> = AppFunctionsSchema[K]['input'];

export type NewFieldClass = Out<'getNewFieldForm'>['classes'][number];
export type NewFieldMatch = Out<'checkNewFieldName'>['matches'][number];
export type SubmitNewFieldInput = In<'submitNewField'>;
export type SubmitNewFieldAnswer = Out<'submitNewField'>;
export type NewFieldAnswer = Out<'getNewField'>;
export type NewFieldHeader = NonNullable<NewFieldAnswer['header']>;
export type NewFieldRequestClass = NewFieldAnswer['classes'][number];

const fn = async () => (await getRayfinClient()).functions;

export const loadClassList = async (objectType: string): Promise<NewFieldClass[]> =>
  unwrapAct(await (await fn()).getNewFieldForm.invoke({ objectType })).classes;

export const checkName = async (name: string, excludeRequestId: number | null): Promise<NewFieldMatch[]> =>
  unwrapAct(await (await fn()).checkNewFieldName.invoke({ name, excludeRequestId: excludeRequestId ?? 0 })).matches;

export const submitNewField = async (input: SubmitNewFieldInput): Promise<SubmitNewFieldAnswer> => unwrapAct(await (await fn()).submitNewField.invoke(input));

export const loadNewField = async (requestId: number): Promise<NewFieldAnswer> => unwrapAct(await (await fn()).getNewField.invoke({ requestId }));
