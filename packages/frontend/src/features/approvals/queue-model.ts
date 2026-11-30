/**
 * The rules of screen S-2 (Approvals) that need no React and no network, so they can be tested on
 * their own: the six tabs, what the address holds, how a row is described, and how rows are selected
 * for a bulk approval.
 *
 * Which request belongs to which tab, who may decide it, and the order of the list are all decided in
 * T-SQL (`app.usp_request_queue`); nothing here re-implements them. This file only turns what the
 * server answered into words and into the address bar.
 */
import type { BulkResultRow, QueueFacet, QueueRow } from './queue-api';

// ---- the seven tabs (MIG-3: the SAP lifecycle, D-26) ---------------------------------------

export type TabId = 'RESPONSIBLE' | 'ACCOUNTABLE' | 'RETURNED' | 'IN_SAP_FLOW' | 'CLOSED' | 'REJECTED' | 'MY_REQUESTS';

/** The key of the tab's number in the answer's `counts`. */
export type CountKey = 'responsible' | 'accountable' | 'returned' | 'inSapFlow' | 'closed' | 'rejected' | 'mine';

export interface TabDef {
  id: TabId;
  label: string;
  countKey: CountKey;
  /** The two tabs where a person acts: they show checkboxes and the bulk button. */
  pending: boolean;
  /**
   * False where the age filter means nothing: it counts the hours a request has been OPEN, and an approved
   * or rejected request is closed. The server ignores it there, so the screen disables it and never sends it.
   */
  ageApplies: boolean;
  emptyTitle: string;
  /** Starts with the client's own wording from the compressor queue (REF-16). */
  emptyHint: string;
}

const NONE_FOR_USER = 'No requests match this tab for the logged-in user.';

export const QUEUE_TABS: readonly TabDef[] = [
  {
    id: 'RESPONSIBLE',
    label: 'My Responsible',
    countKey: 'responsible',
    pending: true,
    ageApplies: true,
    emptyTitle: 'Nothing waiting for your first approval',
    emptyHint: `${NONE_FOR_USER} A request appears here when it is routed to a group you belong to and needs the first, responsible, approval.`,
  },
  {
    id: 'ACCOUNTABLE',
    label: 'My Accountable',
    countKey: 'accountable',
    pending: true,
    ageApplies: true,
    emptyTitle: 'Nothing waiting for your final approval',
    emptyHint: `${NONE_FOR_USER} A request appears here after the responsible stage approved it and it is routed to a group you belong to.`,
  },
  {
    id: 'RETURNED',
    label: 'Returned to me',
    countKey: 'returned',
    pending: false,
    ageApplies: true,
    emptyTitle: 'Nothing has been returned to you',
    emptyHint: `${NONE_FOR_USER} An approver returns a request with a comment when it needs correcting, and a rule may flag a field without a value; it then appears here for the person or group that holds it.`,
  },
  {
    id: 'IN_SAP_FLOW',
    label: 'In SAP flow',
    countKey: 'inSapFlow',
    pending: false,
    ageApplies: false,
    emptyTitle: 'Nothing on its way to SAP',
    emptyHint: 'Requests approved at both stages and not yet verified in SAP are listed here: in gold, in an EVOLVE file, or where SAP shows another value. Everyone can see them.',
  },
  {
    id: 'CLOSED',
    label: 'Closed',
    countKey: 'closed',
    pending: false,
    ageApplies: false,
    emptyTitle: 'No closed requests yet',
    emptyHint: 'Verified in SAP, applied in ATLAS only, not applied because the value changed (stale), superseded or withdrawn. Everyone can see them.',
  },
  {
    id: 'REJECTED',
    label: 'Rejected',
    countKey: 'rejected',
    pending: false,
    ageApplies: false,
    emptyTitle: 'No rejected requests',
    emptyHint: 'Requests an approver rejected, with the reason, are listed here. Everyone can see them.',
  },
  {
    id: 'MY_REQUESTS',
    label: 'My Requests',
    countKey: 'mine',
    pending: false,
    ageApplies: true,
    emptyTitle: 'You have not raised any requests',
    emptyHint: `${NONE_FOR_USER} Open a heater and choose Request change to propose a change; your requests, in any status, are listed here.`,
  },
];

export const DEFAULT_TAB: TabId = 'RESPONSIBLE';

/** The tab for an address value; anything unknown is the first tab. */
export function tabById(value: string | null | undefined): TabDef {
  return QUEUE_TABS.find((t) => t.id === value) ?? (QUEUE_TABS[0] as TabDef);
}

// ---- what the person asked for (the address bar) ----------------------------------------

export const PAGE_SIZES: readonly number[] = [25, 50, 100];
export const DEFAULT_PAGE_SIZE = 25;
/** The most requests one bulk approval may name (the function refuses more). */
export const BULK_LIMIT = 100;

export interface AgeOption {
  /** Sent as `minAgeHours`; 0 = any age. */
  hours: number;
  label: string;
}

export const AGE_OPTIONS: readonly AgeOption[] = [
  { hours: 0, label: 'Any age' },
  { hours: 24, label: 'Over 1 day' },
  { hours: 72, label: 'Over 3 days' },
  { hours: 168, label: 'Over 7 days' },
];

/** What the address holds. The row offset is deliberately NOT here: a pasted link opens page 1. */
export interface QueueCriteria {
  tab: TabId;
  /** Empty = no filter, like the ones below. */
  profitCenter: string;
  /** A target key from the TARGET facet (e.g. `equipment|manufacturer|`). */
  target: string;
  ruleId: string;
  /** Gold's sync status from the SAP_STATUS facet. */
  sapStatus: string;
  /** True = only requests on objects of the heater population (D-34). */
  heatersOnly: boolean;
  /** 0 = any age. */
  minAgeHours: number;
  /** Only requests that carry a note (the "TBD" ones). */
  noteOnly: boolean;
  pageSize: number;
}

/** Reads the criteria from the address query; anything unreadable falls back to a default. */
export function criteriaFromQuery(query: URLSearchParams): QueueCriteria {
  const tab = tabById(query.get('tab'));
  const age = Number(query.get('age'));
  const size = Number(query.get('size'));
  return {
    tab: tab.id,
    profitCenter: (query.get('pc') ?? '').trim(),
    target: (query.get('target') ?? '').trim(),
    ruleId: (query.get('rule') ?? '').trim(),
    sapStatus: (query.get('sap') ?? '').trim(),
    heatersOnly: query.get('heaters') === '1',
    // A pasted link may carry an age on a tab where it means nothing: it is dropped, not kept hidden.
    minAgeHours: tab.ageApplies && AGE_OPTIONS.some((o) => o.hours === age) ? age : 0,
    noteOnly: query.get('note') === '1',
    pageSize: PAGE_SIZES.includes(size) ? size : DEFAULT_PAGE_SIZE,
  };
}

/** The address query for the criteria; values that equal the default are left out. */
export function queryFromCriteria(c: QueueCriteria): Record<string, string | undefined> {
  return {
    tab: c.tab === DEFAULT_TAB ? undefined : c.tab,
    pc: c.profitCenter || undefined,
    target: c.target || undefined,
    rule: c.ruleId || undefined,
    sap: c.sapStatus || undefined,
    heaters: c.heatersOnly ? '1' : undefined,
    age: c.minAgeHours > 0 ? String(c.minAgeHours) : undefined,
    note: c.noteOnly ? '1' : undefined,
    size: c.pageSize === DEFAULT_PAGE_SIZE ? undefined : String(c.pageSize),
  };
}

/** One key for everything that changes the list; the page position is kept apart from it. */
export const criteriaKey = (c: QueueCriteria): string =>
  [c.tab, c.profitCenter, c.target, c.ruleId, c.sapStatus, c.heatersOnly ? 1 : 0, c.minAgeHours, c.noteOnly ? 1 : 0, c.pageSize].join('|');

export const hasFilters = (c: QueueCriteria): boolean =>
  c.profitCenter !== '' || c.target !== '' || c.ruleId !== '' || c.sapStatus !== '' || c.heatersOnly || c.minAgeHours > 0 || c.noteOnly;

/** How many filters are applied (the tab and the page size are not filters), for the badge on the Filters button. */
export const filterCount = (c: QueueCriteria): number =>
  [c.profitCenter !== '', c.target !== '', c.ruleId !== '', c.sapStatus !== '', c.heatersOnly, c.minAgeHours > 0, c.noteOnly].filter(Boolean).length;

/** The same tab and page size with no filter. */
export const withoutFilters = (c: QueueCriteria): QueueCriteria => ({
  ...c,
  profitCenter: '',
  target: '',
  ruleId: '',
  sapStatus: '',
  heatersOnly: false,
  minAgeHours: 0,
  noteOnly: false,
});

/**
 * Another tab starts with no filter: the filter choices (profit centres, fields, rules) come from the
 * tab's own rows, so a choice made on one tab could hide every row of the next.
 */
export const switchTab = (c: QueueCriteria, tab: TabId): QueueCriteria => ({ ...withoutFilters(c), tab });

// ---- the three filter lists -------------------------------------------------------------

export interface FilterOption {
  value: string;
  label: string;
}

/**
 * The choices of one filter, from the answer's `facets` (the distinct values of the tab's rows). The
 * value now in the address is always offered, even when the tab has no such row, so the control never
 * shows a value that is not its own.
 */
export function facetOptions(facets: readonly QueueFacet[], kind: string, current: string): FilterOption[] {
  const options = facets
    .filter((f) => f.kind === kind)
    .map((f) => ({ value: f.value, label: `${f.label || f.value} (${f.n})` }))
    .sort((a, b) => a.label.localeCompare(b.label));
  if (current !== '' && !options.some((o) => o.value === current)) options.push({ value: current, label: current });
  return options;
}

// ---- how a row is described -------------------------------------------------------------

export type Tone = 'neutral' | 'warning' | 'success' | 'info';

const STATUS: Readonly<Record<string, { label: string; tone: Tone }>> = {
  NEEDS_VALUE: { label: 'Needs a value', tone: 'warning' },
  PENDING_RESPONSIBLE: { label: 'Awaiting responsible', tone: 'warning' },
  PENDING_ACCOUNTABLE: { label: 'Awaiting accountable', tone: 'warning' },
  RETURNED: { label: 'Returned', tone: 'info' },
  APPROVED: { label: 'Approved, waiting for gold', tone: 'info' },
  APPLIED: { label: 'In gold, waiting for SAP', tone: 'info' },
  SUBMITTED: { label: 'Sent to SAP', tone: 'info' },
  SAP_MISMATCH: { label: 'SAP shows another value', tone: 'warning' },
  SAP_REJECTED: { label: 'SAP rejected', tone: 'warning' },
  SAP_VERIFIED: { label: 'Verified in SAP', tone: 'success' },
  ATLAS_ONLY: { label: 'Applied (ATLAS only)', tone: 'success' },
  STALE: { label: 'Stale: not applied', tone: 'neutral' },
  SUPERSEDED: { label: 'Superseded', tone: 'neutral' },
  REJECTED: { label: 'Rejected', tone: 'neutral' },
  CANCELLED: { label: 'Withdrawn', tone: 'neutral' },
};

export function statusView(status: string): { label: string; tone: Tone } {
  return STATUS[status] ?? { label: status.toLowerCase().replace(/_/g, ' '), tone: 'neutral' };
}

/** Hours open as people read it: "5 h" up to two days, then "3 d"; a closed request has none. */
export function ageText(hours: number | null | undefined): string {
  if (hours === null || hours === undefined || !Number.isFinite(hours) || hours < 0) return '';
  if (hours < 1) return '<1 h';
  if (hours < 48) return `${Math.floor(hours)} h`;
  return `${Math.floor(hours / 24)} d`;
}

type SourceInput = Pick<QueueRow, 'sourceLabel' | 'sourceType' | 'requestedBy'>;

/**
 * Where the request came from: the label ("Rule HEATER_DUTY v2", "Field submission") and, for a person's
 * request, who submitted it. A request raised by the system (a rule run, an import) has no submitter to
 * show: its label already says which.
 */
export function sourceView(row: SourceInput): { label: string; by: string | null } {
  const system = row.requestedBy.toLowerCase().startsWith('system:');
  return { label: row.sourceLabel, by: system || row.sourceType === 'BUSINESS_RULE' ? null : row.requestedBy };
}

type TimeInput = Pick<QueueRow, 'sourceType' | 'detectedAtUtc' | 'requestedAtUtc'>;

/** The time to show: when the rule found it (rule requests) or when the person submitted it. */
export function timeView(row: TimeInput): { label: 'Detected' | 'Submitted'; iso: string | null } {
  if (row.sourceType === 'BUSINESS_RULE' && row.detectedAtUtc) return { label: 'Detected', iso: row.detectedAtUtc };
  return { label: 'Submitted', iso: row.requestedAtUtc };
}

/** "TBD" is a badge (PTD-06: fired / unfired is flagged to be decided); any other note is plain text. */
export function noteView(note: string | null | undefined): { tbd: boolean; text: string } | null {
  const text = (note ?? '').trim();
  if (text === '') return null;
  return { tbd: text.toUpperCase() === 'TBD', text };
}

// ---- selecting rows for a bulk approval ----------------------------------------------------

type Selectable = Pick<QueueRow, 'requestId' | 'canApprove'>;

/**
 * Only a request the server says the person may APPROVE can be selected (`canApprove`, not `canDecide`:
 * a person who approved the first stage may still reject or return the second, but not approve it).
 */
export const selectableIds = (rows: readonly Selectable[]): number[] =>
  rows.filter((r) => r.canApprove).map((r) => r.requestId);

/** The selection restricted to what is still on the page and approvable (a reload may have changed rows). */
export function pruneSelection(selected: ReadonlySet<number>, rows: readonly Selectable[]): ReadonlySet<number> {
  const allowed = new Set(selectableIds(rows));
  return new Set([...selected].filter((id) => allowed.has(id)));
}

export function toggleId(selected: ReadonlySet<number>, id: number): ReadonlySet<number> {
  const next = new Set(selected);
  if (next.has(id)) next.delete(id);
  else next.add(id);
  return next;
}

/** True when there is something to select and all of it is selected. */
export function allSelected(selected: ReadonlySet<number>, rows: readonly Selectable[]): boolean {
  const ids = selectableIds(rows);
  return ids.length > 0 && ids.every((id) => selected.has(id));
}

/** "Select all on this page": every approvable row, or nothing when they all are selected already. */
export function toggleAll(selected: ReadonlySet<number>, rows: readonly Selectable[]): ReadonlySet<number> {
  return allSelected(selected, rows) ? new Set<number>() : new Set(selectableIds(rows));
}

/** Request numbers in the order of the page, as the bulk function wants them. */
export const orderedSelection = (selected: ReadonlySet<number>, rows: readonly Selectable[]): number[] =>
  selectableIds(rows).filter((id) => selected.has(id));

// ---- paging text ------------------------------------------------------------------------

/** "21 to 40 of 130"; "No rows" when the list is empty. */
export function rangeText(offset: number, shown: number, total: number): string {
  if (shown === 0 || total === 0) return 'No rows';
  return `${offset + 1} to ${offset + shown} of ${total}`;
}

// ---- the bulk result ----------------------------------------------------------------------

const APPLIED = ['APPLIED', 'ALREADY_APPLIED'];

/** A final approval that waits for the data engineer's build (D-95): listed apart from apply problems. */
export const isWaiting = (row: Pick<BulkResultRow, 'outcome' | 'apply'>): boolean => row.outcome === 'DECIDED' && row.apply?.outcome === 'WAITING';

/**
 * For a final approval whose apply in gold did not complete (03 section 4.4): the sentence for the result list. The
 * approval itself always stands (a decision is never undone by gold, 03 section 5). DEFERRED = the time budget of the
 * bulk approval was spent; the nightly build applies it. WAITING = no build of the data engineer is connected yet: not a
 * problem, the change is applied once it is (D-95). Null when there is nothing to say.
 */
export function applyNote(row: Pick<BulkResultRow, 'outcome' | 'apply'>): string | null {
  if (row.outcome !== 'DECIDED' || row.apply === null) return null;
  if (APPLIED.includes(row.apply.outcome)) return null;
  if (isWaiting(row)) return 'Waiting for gold';
  if (row.apply.outcome === 'DEFERRED') return 'approved; the nightly build will apply it in gold (this batch used its time).';
  if (row.apply.outcome === 'STALE') return 'approved, but not applied: the value in gold changed since the request (stale).';
  const why = row.apply.message || row.apply.outcome;
  return `approved; not yet in gold: ${why}`;
}
