/**
 * How the rule screens word and colour what the server sends (S-9 and the S-5 badges, APP-5). Pure functions only, so
 * they are tested without a browser. The server decides every status; this file only names it.
 */
import { badge } from '@/components/ui';

/** V-17 / DA-31: the client's words for the two request modes. */
export function requestModeLabel(mode: string | null): string {
  if (mode === 'CREATE_REQUEST') return 'Auto-route';
  if (mode === 'REPORT_ONLY') return 'Manual (report only)';
  return mode ?? 'Unknown';
}

export function requestModeHint(mode: string | null): string {
  if (mode === 'CREATE_REQUEST') return 'Each finding becomes a change request for the approver groups.';
  if (mode === 'REPORT_ONLY') return 'Findings are reported only; a person decides whether to raise a request.';
  return '';
}

export function severityBadge(severity: string | null): string {
  return severity === 'ERROR' ? badge.warning : badge.neutral;
}

/** The catalogue status of a rule (app.vw_rule_catalog.catalog_status) and the status of one version. */
export function ruleStatusLabel(status: string | null): string {
  switch (status) {
    case 'PUBLISHED':
      return 'Published';
    case 'DRAFT':
      return 'Draft';
    case 'TESTED':
      return 'Tested';
    case 'RETIRED':
      return 'Retired';
    default:
      return status ?? 'Unknown';
  }
}

export function ruleStatusBadge(status: string | null): string {
  if (status === 'PUBLISHED') return badge.success;
  if (status === 'DRAFT' || status === 'TESTED') return badge.info;
  return badge.neutral;
}

export function runStatusBadge(status: string | null): string {
  if (status === 'SUCCEEDED') return badge.success;
  if (status === 'FAILED' || status === 'TIMEOUT') return badge.warning;
  return badge.neutral;
}

/** A rule's verdict on one equipment (app.vw_equipment_rule_status.rule_status). */
export function verdictLabel(status: string): string {
  if (status === 'INVALID') return 'Invalid';
  if (status === 'VALID') return 'Valid';
  if (status === 'NOT_RUN') return 'Not run yet';
  return status;
}

export function verdictBadge(status: string): string {
  if (status === 'INVALID') return badge.warning;
  if (status === 'VALID') return badge.success;
  return badge.neutral;
}

/** What the rule result points at, in words: "manufacturer", "VE_FIRED_OR_UNFIRED (class X)", "class X". */
export function targetText(t: {
  targetTable: string | null;
  columnName: string | null;
  className: string | null;
  characteristicName: string | null;
}): string {
  if (t.characteristicName) return t.className ? `${t.characteristicName} (class ${t.className})` : t.characteristicName;
  if (t.columnName) return t.columnName;
  if (t.targetTable === 'equipment_class' || t.targetTable === 'floc_class') return t.className ? `class ${t.className}` : 'a class';
  return t.targetTable ?? 'unknown target';
}

/** The classes a rule applies to: '*' means every class. */
export function classesText(classes: string | null): string {
  if (classes === null || classes.trim() === '') return 'No class named';
  const list = classes.split(',').map((c) => c.trim()).filter((c) => c !== '');
  return list.includes('*') ? 'Every class' : list.join(', ');
}

/** What happened to a finding in the app (app.rule_result_request.outcome). */
export function outcomeLabel(outcome: string | null, requestMode: string | null): string {
  switch (outcome) {
    case 'CREATED':
      return 'Request created';
    case 'NEEDS_VALUE_CREATED':
      return 'Request created, needs a value';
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
    case null:
      return requestMode === 'REPORT_ONLY' ? 'Reported only' : 'Not processed yet';
    default:
      return outcome;
  }
}

/**
 * Where the rules come from, for the notice on top of S-9 (RUL-09). Null = the data engineer's own engine (nothing to
 * say). Since MIG-9 the app's stand-in engine runs the rules over the data engineer's seed, not over synthetic data.
 */
export function sourceNotice(rulesSource: string | null): string | null {
  // RULES (app.fn_rules_source) or GOLD (older answers): the data engineer's engine and tables
  if (rulesSource === 'RULES' || rulesSource === 'GOLD') return null;
  return "These rules run on the app's stand-in rules engine, over the data engineer's seed data (the same heaters as the other pages). The stand-in keeps the rule definitions, runs and findings until the data engineer's rules engine is connected; then the app switches to it.";
}

/** The reason the S-5 "Fix" dialog starts with. The server limits a reason to 400 characters. */
export function fixReason(ruleId: string, violation: string | null): string {
  const text = `Rule ${ruleId}: ${violation ?? 'flagged by the rule'}`;
  return text.length > 400 ? text.slice(0, 400) : text;
}
