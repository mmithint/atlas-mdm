/**
 * The New heater request's calls (APP-7b; PLAN_3.0/11 section 9). Each is one function (packages/functions/src/
 * new-record.ts), which runs one procedure; every rule is decided there. `unwrapAct` turns a refused or failed answer
 * into an exception carrying the server's own sentence. Photos use the Field view's uploadPhoto with the form's id.
 */
import type { AppFunctionsSchema } from '@rayfin-app/functions/types';

import { unwrapAct } from '@/lib/act-answer';
import { getRayfinClient } from '@/lib/rayfin-client';

type Out<K extends keyof AppFunctionsSchema> = AppFunctionsSchema[K]['output'];

export type ParentFloc = Out<'searchParentFloc'>['flocs'][number];
export type NewRecordForm = Out<'getNewRecordForm'>;
export type NewRecordParent = NonNullable<NewRecordForm['parent']>;
export type NewRecordField = NewRecordForm['fields'][number];
export type NewRecordListValue = NewRecordForm['lists'][number];
export type NewRecordCandidate = Out<'findNewRecordCandidates'>['candidates'][number];
export type SubmitNewRecordAnswer = Out<'submitNewRecord'>;
export type NewRecordAnswer = Out<'getNewRecord'>;
export type NewRecordHeader = NonNullable<NewRecordAnswer['header']>;
export type NewRecordValue = NewRecordAnswer['values'][number];
export type CompleteAnswer = Out<'completeNewRecord'>;

const fn = async () => (await getRayfinClient()).functions;

export const searchParentFloc = async (q: string): Promise<ParentFloc[]> => unwrapAct(await (await fn()).searchParentFloc.invoke({ q })).flocs;

export const loadNewRecordForm = async (parentAtlasFlocId: number | null, equipClass: string): Promise<NewRecordForm> =>
  unwrapAct(await (await fn()).getNewRecordForm.invoke({ parentAtlasFlocId: parentAtlasFlocId ?? 0, equipClass }));

export interface CandidateQuery {
  parentAtlasFlocId: number | null;
  pidTag: string;
  techId: string;
  serial: string;
  includeAtFloc: boolean;
  excludeRequestId: number | null;
}

export const findCandidates = async (q: CandidateQuery): Promise<NewRecordCandidate[]> =>
  unwrapAct(
    await (await fn()).findNewRecordCandidates.invoke({
      parentAtlasFlocId: q.parentAtlasFlocId ?? 0,
      pidTag: q.pidTag,
      techId: q.techId,
      serial: q.serial,
      includeAtFloc: q.includeAtFloc ? 1 : 0,
      excludeRequestId: q.excludeRequestId ?? 0,
    })
  ).candidates;

export interface FieldFacts {
  searchMode: string;
  businessUnit: string;
  subAsset: string;
  facility: string;
  well: string;
  latitude: string;
  longitude: string;
}

export const NO_FIELD_FACTS: FieldFacts = { searchMode: '', businessUnit: '', subAsset: '', facility: '', well: '', latitude: '', longitude: '' };

export interface SubmitInput {
  submissionId: string;
  parentAtlasFlocId: number;
  valuesJson: string;
  reason: string;
  facts: FieldFacts;
  requestId: number | null;
}

export const submitNewRecord = async (i: SubmitInput): Promise<SubmitNewRecordAnswer> =>
  unwrapAct(
    await (await fn()).submitNewRecord.invoke({
      submissionId: i.submissionId,
      parentAtlasFlocId: i.parentAtlasFlocId,
      valuesJson: i.valuesJson,
      reason: i.reason,
      comment: '',
      ...i.facts,
      deviceEntryUtc: i.facts.searchMode === '' ? '' : new Date().toISOString(),
      requestId: i.requestId ?? 0,
    })
  );

export const loadNewRecord = async (requestId: number): Promise<NewRecordAnswer> => unwrapAct(await (await fn()).getNewRecord.invoke({ requestId }));

export const completeNewRecord = async (requestId: number, valuesJson: string, expectedStatus: string): Promise<CompleteAnswer> =>
  unwrapAct(await (await fn()).completeNewRecord.invoke({ requestId, valuesJson, expectedStatus, comment: '' }));
