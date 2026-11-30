/**
 * Home's derived figures (APP-8; D-130 to D-135). The server computes every count; this file only turns them into
 * shares and labels for the screen, so each rule stays testable without rendering.
 */
import type { HomeSummary } from './home-api';

/** The 2027 goal for key fields verified (POC-APP-25); a target line, not a POC pass mark. */
export const VERIFIED_TARGET_PCT = 75;

/** Share of clean heaters, or null when no rule is in force or there is no heater (D-133). */
export function cleanPct(s: HomeSummary): number | null {
  if (s.rulesInForce === 0 || s.heatersClean === null || s.heaterCount === 0) return null;
  return (s.heatersClean * 100) / s.heaterCount;
}

/** Width of a bar as a share of the largest value (0 to 100); 0 when everything is 0. */
export function barWidth(value: number, max: number): number {
  if (max <= 0 || value <= 0) return 0;
  return Math.min(100, (value * 100) / max);
}

/** "Succeeded" for SUCCEEDED and so on; null stays null. */
export function runStatusLabel(status: string | null): string | null {
  if (!status) return null;
  const s = status.toUpperCase();
  if (s === 'SUCCEEDED') return 'Succeeded';
  if (s === 'FAILED') return 'Failed';
  if (s === 'RUNNING') return 'Running';
  return s.charAt(0) + s.slice(1).toLowerCase();
}

export const plural = (n: number, one: string, many: string): string => `${n} ${n === 1 ? one : many}`;
