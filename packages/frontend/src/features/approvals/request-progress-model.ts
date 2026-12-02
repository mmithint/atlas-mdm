/**
 * What the request progress stepper of S-3 says, as plain functions so each sentence can be tested on its own.
 *
 * The stepper shows nothing the page does not already know: the stage and status of the request, who submitted it,
 * the two groups, who approved each stage (the history events) and gold's SAP status. It only lays them out as
 * steps. A request that is not moving along the two stages and the SAP export (a draft, a returned, rejected or
 * withdrawn one) has no steps to draw, so `progressSteps` answers `null` and the page leaves the stepper out.
 */
import { isBlank } from '@/lib/format';
import { sapStatusText } from '@/lib/request-status';

import type { DetailRow, EventRow } from './request-api';
import { actorText, stageLabel } from './request-model';

export type StepState = 'done' | 'current' | 'upcoming';

export type StepKey = 'submitted' | 'responsible' | 'accountable' | 'sap';

export interface ProgressStep {
  key: StepKey;
  /** Without its number; the component writes "2. " in front. */
  label: string;
  /** The same step in fewer words, for the row layout when the card is too narrow for `label`. */
  shortLabel: string;
  /** The line under the label: who and when, a group, or the SAP wording; null when there is nothing to say. */
  detail: string | null;
  state: StepState;
}

export interface Progress {
  steps: ProgressStep[];
  /** Index of the step that is waiting now; the last index when every step is done. Drives the filled part of the line. */
  reached: number;
}

type StepRequest = Pick<
  DetailRow,
  'requestStatus' | 'sourceType' | 'requestedBy' | 'requestedAtUtc' | 'responsibleGroup' | 'accountableGroup' | 'sapSyncStatus'
>;
type StepEvent = Pick<EventRow, 'eventId' | 'eventType' | 'actor' | 'occurredAtUtc'>;

/** The SAP step's line before gold has said anything; the Audit & routing tab says the same. */
export const SAP_NOT_IN_FLOW = 'Not in the SAP flow yet';

/** Gold's last two sync statuses: SAP holds the value, or SAP was never needed. Nothing is left to wait for. */
const SAP_DONE: readonly string[] = ['InSync', 'AtlasOnly'];

const SHORT_UTC = new Intl.DateTimeFormat('en-GB', {
  day: 'numeric',
  month: 'short',
  hour: '2-digit',
  minute: '2-digit',
  hourCycle: 'h23',
  timeZone: 'UTC',
});

/** `17 Nov, 09:30` (UTC): the stepper has room for little; the full time is on the page below. Blank stays null. */
export function shortUtc(value: string | null | undefined): string | null {
  if (isBlank(value)) return null;
  const date = new Date(String(value));
  if (Number.isNaN(date.getTime())) return null;
  const part = (type: Intl.DateTimeFormatPartTypes): string => SHORT_UTC.formatToParts(date).find((p) => p.type === type)?.value ?? '';
  return `${part('day')} ${part('month')}, ${part('hour')}:${part('minute')}`;
}

const join = (parts: readonly (string | null)[]): string | null => {
  const kept = parts.filter((p): p is string => p !== null && p !== '');
  return kept.length > 0 ? kept.join(' · ') : null;
};

const capitalise = (text: string): string => `${text.charAt(0).toUpperCase()}${text.slice(1)}`;

/** The latest event of one type: a returned request can be approved at a stage more than once. */
function latest(events: readonly StepEvent[], type: string): StepEvent | null {
  let found: StepEvent | null = null;
  for (const event of events) if (event.eventType === type && (found === null || event.eventId > found.eventId)) found = event;
  return found;
}

function who(event: StepEvent | null, fallback: string | null | undefined): string | null {
  if (event !== null) return join([actorText(event.actor), shortUtc(event.occurredAtUtc)]);
  return isBlank(fallback) ? null : String(fallback);
}

/**
 * The steps for a request, or null when it is not on the way through the approval (so the page draws no stepper).
 *
 * Submitted, the responsible stage, the accountable stage, then SAP export. A new field request ends at the second
 * approval (it is sent to SAP governance and nothing more is tracked in the app), so it has three steps.
 */
export function progressSteps(request: StepRequest, events: readonly StepEvent[]): Progress | null {
  let waiting: number;
  switch (request.requestStatus) {
    case 'PENDING_RESPONSIBLE':
      waiting = 1;
      break;
    case 'PENDING_ACCOUNTABLE':
      waiting = 2;
      break;
    case 'APPROVED':
      waiting = 3;
      break;
    default:
      return null;
  }

  const governance = request.sourceType === 'NEW_CHARACTERISTIC';
  const count = governance ? 3 : 4;
  // Approved: the SAP export is what is left, unless gold has already said SAP matches (or is not needed).
  if (request.requestStatus === 'APPROVED' && (governance || (request.sapSyncStatus !== null && SAP_DONE.includes(request.sapSyncStatus)))) {
    waiting = count;
  }

  const stateOf = (index: number): StepState => (index < waiting ? 'done' : index === waiting ? 'current' : 'upcoming');

  const steps: ProgressStep[] = [
    { key: 'submitted', label: 'Submitted', shortLabel: 'Submitted', detail: join([actorText(request.requestedBy), shortUtc(request.requestedAtUtc)]), state: stateOf(0) },
    {
      key: 'responsible',
      label: stageLabel('RESPONSIBLE'),
      shortLabel: 'Responsible', // the step number already says "first"
      detail: stateOf(1) === 'done' ? who(latest(events, 'RESPONSIBLE_APPROVED'), request.responsibleGroup) : who(null, request.responsibleGroup),
      state: stateOf(1),
    },
    {
      key: 'accountable',
      label: stageLabel('ACCOUNTABLE'),
      shortLabel: 'Accountable', // the step number already says "second"
      detail: stateOf(2) === 'done' ? who(latest(events, 'ACCOUNTABLE_APPROVED'), request.accountableGroup) : who(null, request.accountableGroup),
      state: stateOf(2),
    },
  ];
  if (!governance) {
    const sap = sapStatusText(request.sapSyncStatus);
    steps.push({ key: 'sap', label: 'SAP export', shortLabel: 'SAP export', detail: capitalise(sap ?? SAP_NOT_IN_FLOW), state: stateOf(3) });
  }

  return { steps, reached: Math.min(waiting, steps.length - 1) };
}
