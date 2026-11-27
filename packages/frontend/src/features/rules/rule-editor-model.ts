/**
 * The rule editor's pure helpers (S-9, MIG-7 / APP-6): the table tokens a rule may use, reading the class list and the
 * test fixtures the author types, a line diff between two versions of a query, and the words for a preview outcome.
 * No server rule lives here: the procedures check everything again (FINAL_PLAN_2.0/03 section 4.5).
 */
import { badge } from '@/components/ui';

import type { RunAnswer } from './rule-editor-api';

/** The 15 table tokens of the rule contract (handoff 7.1), with what each stands for. */
export const TOKENS: readonly { token: string; meaning: string }[] = [
  { token: '{EQUIPMENT}', meaning: 'Golden equipment records (one row per equipment)' },
  { token: '{EQUIPMENT_CLASS}', meaning: 'Classes assigned to each equipment' },
  { token: '{EQUIPMENT_CHAR}', meaning: 'Characteristic values of each equipment, by class' },
  { token: '{FLOC}', meaning: 'Golden functional locations' },
  { token: '{FLOC_CLASS}', meaning: 'Classes assigned to each functional location' },
  { token: '{FLOC_CHAR}', meaning: 'Characteristic values of each functional location' },
  { token: '{POPULATION}', meaning: 'Population members (POV_HEATER: the heaters in scope, with subgroup)' },
  { token: '{SAP_EQUIPMENT}', meaning: 'The equipment as SAP has it now (the SAP baseline)' },
  { token: '{SAP_FLOC}', meaning: 'The functional locations as SAP has them now' },
  { token: '{CLASS_CHAR_DEF}', meaning: 'Which characteristics each class defines (type, length, unit)' },
  { token: '{CLASS_CHAR_VALUE}', meaning: 'The allowed values of list characteristics' },
  { token: '{DOMAIN}', meaning: 'Code lists (user status, object type, planner group, ...)' },
  { token: '{CLASS_COMBINATION_MAP}', meaning: 'Wrong class combinations and their corrections' },
  { token: '{VALUE_ALIAS}', meaning: 'Alias values and the value they stand for (e.g. manufacturer names)' },
  { token: '{DATA_CORRECTION}', meaning: 'Corrections from the client\'s correction files' },
];

/** The columns every rule returns (handoff 7.1), and the optional ones the engine keeps (DA-12). */
export const CONTRACT_COLUMNS = [
  'entity_type',
  'atlas_entity_id',
  'target_table',
  'column_name',
  'characteristic_name',
  'current_value',
  'proposed_value',
  'violation_description',
] as const;
export const OPTIONAL_COLUMNS = ['note', 'evidence_json', 'class_name', 'change_action'] as const;

/** "HEATER, heater_treater" -> ["HEATER", "HEATER_TREATER"]; "*" alone means every class. */
export function parseClasses(text: string): string[] {
  const list = text
    .split(/[\s,;]+/)
    .map((c) => c.trim().toUpperCase())
    .filter((c) => c !== '');
  return [...new Set(list)];
}

export function classesProblem(list: readonly string[]): string | null {
  if (list.length === 0) return 'Name at least one class, or * for every class.';
  if (list.length > 50) return 'At most 50 classes.';
  const long = list.find((c) => c.length > 20);
  if (long !== undefined) return `"${long}" is longer than 20 characters.`;
  return null;
}

/** "-45, -90" -> [-45, -90]; null when something is not a whole number. */
export function parseIds(text: string): number[] | null {
  const parts = text
    .split(/[\s,;]+/)
    .map((p) => p.trim())
    .filter((p) => p !== '');
  const ids = parts.map((p) => (/^-?\d{1,10}$/.test(p) ? Number(p) : Number.NaN));
  if (ids.some((n) => !Number.isSafeInteger(n))) return null;
  return [...new Set(ids)];
}

/**
 * The fixtures as the save function takes them, in the data engineer's rules.rule_fixture shape (DA-57, MIG-9): a
 * known-bad object VIOLATES (the rule must flag it), a known-good one PASSES. '' when there are none.
 */
export function fixturesJson(bad: readonly number[], good: readonly number[], entityType = 'EQUIPMENT'): string {
  const row = (id: number, expectedOutcome: 'VIOLATES' | 'PASSES') => ({ entity_type: entityType, atlas_entity_id: id, expected_outcome: expectedOutcome, note: null });
  const rows = [...bad.map((id) => row(id, 'VIOLATES')), ...good.map((id) => row(id, 'PASSES'))];
  return rows.length === 0 ? '' : JSON.stringify(rows);
}

export interface DiffLine {
  kind: 'same' | 'added' | 'removed';
  text: string;
}

/** A line diff of two queries (longest common subsequence). `before` is the older version. */
export function lineDiff(before: string, after: string): DiffLine[] {
  const a = before.split(/\r?\n/);
  const b = after.split(/\r?\n/);
  const n = a.length;
  const m = b.length;
  const lcs: number[][] = Array.from({ length: n + 1 }, () => new Array<number>(m + 1).fill(0));
  for (let i = n - 1; i >= 0; i--) {
    for (let j = m - 1; j >= 0; j--) {
      lcs[i]![j] = a[i] === b[j] ? (lcs[i + 1]![j + 1] ?? 0) + 1 : Math.max(lcs[i + 1]![j] ?? 0, lcs[i]![j + 1] ?? 0);
    }
  }
  const out: DiffLine[] = [];
  let i = 0;
  let j = 0;
  while (i < n && j < m) {
    if (a[i] === b[j]) {
      out.push({ kind: 'same', text: a[i] ?? '' });
      i++;
      j++;
    } else if ((lcs[i + 1]![j] ?? 0) >= (lcs[i]![j + 1] ?? 0)) {
      out.push({ kind: 'removed', text: a[i] ?? '' });
      i++;
    } else {
      out.push({ kind: 'added', text: b[j] ?? '' });
      j++;
    }
  }
  while (i < n) out.push({ kind: 'removed', text: a[i++] ?? '' });
  while (j < m) out.push({ kind: 'added', text: b[j++] ?? '' });
  return out;
}

/** What a preview row would become (app.usp_rule_preview would_be). */
export function wouldBeLabel(code: string | null): string {
  switch (code) {
    case 'CREATED':
      return 'New request';
    case 'NEEDS_VALUE_CREATED':
      return 'New request, needs a value';
    case 'DUPLICATE_SUPPRESSED':
      return 'Already requested';
    case 'REJECTION_MEMORY':
      return 'Rejected before';
    case 'BLOCKED_INCOMPATIBLE':
      return 'Blocked by another request';
    case 'INVALID_TARGET':
      return 'Cannot be requested';
    case 'ERROR':
      return 'Error';
    case 'REPORT_ONLY':
      return 'Reported only';
    case 'NOT_CHECKED':
      return 'Not checked (past the first 200)';
    default:
      return code ?? 'Unknown';
  }
}

export function wouldBeBadge(code: string | null): string {
  if (code === 'CREATED' || code === 'NEEDS_VALUE_CREATED') return badge.success;
  if (code === 'INVALID_TARGET' || code === 'ERROR' || code === 'BLOCKED_INCOMPATIBLE') return badge.warning;
  return badge.neutral;
}

/** The editor form as the person types it. */
export interface DraftForm {
  ruleId: string;
  ruleName: string;
  description: string;
  entityType: string;
  severity: string;
  requestMode: string;
  queryText: string;
  ownerGroup: string;
  resolutionGroup: string;
  classes: string;
  badIds: string;
  goodIds: string;
  changeReason: string;
}

export const EMPTY_FORM: DraftForm = {
  ruleId: '',
  ruleName: '',
  description: '',
  entityType: 'EQUIPMENT',
  severity: 'WARN',
  requestMode: 'REPORT_ONLY',
  queryText: '',
  ownerGroup: '',
  resolutionGroup: '',
  classes: '*',
  badIds: '',
  goodIds: '',
  changeReason: '',
};

export const RULE_ID_PATTERN = /^[A-Za-z0-9_.-]{1,64}$/;
export const QUERY_MAX = 8000;

/** The first thing that stops a save, in the order of the form; null = ready. The server checks everything again. */
export function draftProblem(f: DraftForm): string | null {
  if (!RULE_ID_PATTERN.test(f.ruleId.trim())) return 'The rule id: 1 to 64 letters, digits, _ . or -.';
  if (f.ruleName.trim() === '') return 'Give the rule a name.';
  if (f.queryText.trim() === '') return 'Write the query.';
  if (f.queryText.length > QUERY_MAX) return `The query is longer than ${QUERY_MAX} characters.`;
  if (f.ownerGroup.trim() === '') return 'Name the owner group (the group that edits the rule).';
  const classes = classesProblem(parseClasses(f.classes));
  if (classes !== null) return classes;
  if (parseIds(f.badIds) === null || parseIds(f.goodIds) === null) return 'Known-bad and known-good objects are ATLAS ids (whole numbers), separated by commas.';
  if (f.changeReason.trim() === '') return 'Say why you make this change.';
  return null;
}

/** The arguments of saveRuleDraft for the form. */
export function draftArguments(f: DraftForm, isNew: boolean) {
  return {
    isNew: isNew ? 1 : 0,
    ruleId: f.ruleId.trim().toUpperCase(),
    ruleName: f.ruleName.trim(),
    description: f.description.trim(),
    entityType: f.entityType,
    severity: f.severity,
    requestMode: f.requestMode,
    queryText: f.queryText,
    ownerGroup: f.ownerGroup.trim(),
    resolutionGroup: f.resolutionGroup.trim(),
    classesJson: JSON.stringify(parseClasses(f.classes)),
    changeReason: f.changeReason.trim(),
    fixturesJson: fixturesJson(parseIds(f.badIds) ?? [], parseIds(f.goodIds) ?? [], f.entityType),
  };
}

/** The sentence for the answer of "Run rules now" (S-9 catalogue). */
export function runNote(answer: RunAnswer): string {
  if (answer.runId === null) return 'No rule is in force, so nothing ran.';
  const plural = (n: number, word: string) => `${n} ${word}${n === 1 ? '' : 's'}`;
  return `Run ${answer.runId}: ${plural(answer.rulesRun, 'rule')} ran${answer.rulesFailed > 0 ? ` (${answer.rulesFailed} failed)` : ''}, ${plural(answer.results, 'finding')}, ${plural(answer.requestsCreated, 'new request')}, ${answer.requestsSuppressed} already requested or held.`;
}
