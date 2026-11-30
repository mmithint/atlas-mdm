/**
 * The Home function (APP-8; PLAN_3.0/11 section 6; decisions D-67, D-130 to D-136).
 *
 * Thin, like every function (D-03): find out who is calling from the verified token (runner.ts), run ONE procedure,
 * hand the answer back. Every figure is defined and computed in app.usp_home_summary; this file only renames columns.
 * Counts only; nothing about a heater, a request or a person leaves the procedure.
 */
import sql from 'mssql';

import { act, num, str, type Envelope, type Row } from './runner.js';

/** HOME-02: the caller's own Approvals counts (the same numbers as the Approvals tabs). */
export interface HomeMyWork {
  responsible: number;
  accountable: number;
  returned: number;
  mine: number;
}

/** HOME-03 to HOME-05: the same for everyone (HOME-06). */
export interface HomeSummary {
  awaitingExport: number;
  populationCode: string;
  heaterCount: number;
  rulesInForce: number;
  heatersAttention: number;
  /** NULL when no rule is in force (D-133). */
  heatersClean: number | null;
  openViolations: number;
  openErrors: number;
  openWarnings: number;
  /** Average over the whole population, unvisited heaters at 0 (D-134); NULL with no heater. */
  verifiedAvgPct: number | null;
  heatersVisited: number;
  lastRunStatus: string | null;
  lastRunAtUtc: string | null;
  lastRunResultCount: number | null;
  openRequests: number;
  openResponsible: number;
  openAccountable: number;
  openReturned: number;
  openOver7Days: number;
  /** Requested to final approval (D-131). */
  cycleCount: number;
  cycleAvgDays: number | null;
  cycleWithin7Pct: number | null;
}

export type HomeSummaryResult = Envelope & { myWork: HomeMyWork | null; summary: HomeSummary | null };

const n0 = (v: unknown): number => num(v) ?? 0;

export async function runHomeSummary(accessToken: string | null | undefined, getSqlToken: () => string): Promise<HomeSummaryResult> {
  const empty = { myWork: null as HomeMyWork | null, summary: null as HomeSummary | null };
  return act('getHomeSummary', 'read the home page figures', accessToken, getSqlToken, empty, async (pool, email) => {
    const r = await pool.request().input('actor_email', sql.NVarChar(256), email).execute<Row>('app.usp_home_summary');
    const sets = (r.recordsets ?? []) as Row[][];
    const w = sets[0]?.[0];
    const s = sets[1]?.[0];
    return {
      myWork: w
        ? { responsible: n0(w['responsible_count']), accountable: n0(w['accountable_count']), returned: n0(w['returned_count']), mine: n0(w['mine_count']) }
        : null,
      summary: s
        ? {
            awaitingExport: n0(s['awaiting_export_count']),
            populationCode: str(s['population_code']) ?? '',
            heaterCount: n0(s['heater_count']),
            rulesInForce: n0(s['rules_in_force']),
            heatersAttention: n0(s['heaters_attention']),
            heatersClean: num(s['heaters_clean']),
            openViolations: n0(s['open_violations']),
            openErrors: n0(s['open_errors']),
            openWarnings: n0(s['open_warnings']),
            verifiedAvgPct: num(s['verified_avg_pct']),
            heatersVisited: n0(s['heaters_visited']),
            lastRunStatus: str(s['last_run_status']),
            lastRunAtUtc: str(s['last_run_at_utc']),
            lastRunResultCount: num(s['last_run_result_count']),
            openRequests: n0(s['open_requests']),
            openResponsible: n0(s['open_responsible']),
            openAccountable: n0(s['open_accountable']),
            openReturned: n0(s['open_returned']),
            openOver7Days: n0(s['open_over_7_days']),
            cycleCount: n0(s['cycle_count']),
            cycleAvgDays: num(s['cycle_avg_days']),
            cycleWithin7Pct: num(s['cycle_within_7_pct']),
          }
        : null,
    };
  });
}
