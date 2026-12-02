/**
 * PROTOTYPE. Synthetic data for the Home dashboard: 12 months of verification history, 30/90 days of KPI history,
 * verification per profit centre, request flows and activity. Seeded, so a scope and period always show the same
 * numbers. "All · 30d" matches the queue today: 14 open (8 stage 1, 4 stage 2, 2 returned), 6 awaiting export.
 * No real names or IDs. Replace with the Home summary function when it is built.
 */
import { hrefFor } from '@/app/router';

export type Role = 'approver' | 'field' | 'hse';
export type Period = 7 | 30 | 90;
export type Unit = '%' | 'days' | 'count';

export const PERIODS: readonly Period[] = [7, 30, 90];
export const TARGET = 75;

/** Profit centres, with their share of the fleet and key-fields-verified %. */
export const AREAS: readonly { name: string; share: number; pct: number }[] = [
  { name: 'OP RES DB NM', share: 0.2, pct: 38 },
  { name: 'OP RES MB', share: 0.12, pct: 52 },
  { name: 'OP RES DB TX', share: 0.11, pct: 61 },
  { name: 'OP RES MB CROWNROCK', share: 0.08, pct: 44 },
  { name: 'OP EOR', share: 0.1, pct: 79 },
  { name: 'OP EOR GAS PLANT', share: 0.07, pct: 83 },
  { name: 'OP EOR CO2 OPS', share: 0.08, pct: 71 },
  { name: 'ROCKIES-DJ BASIN', share: 0.1, pct: 66 },
  { name: 'ROCKIES-OTHER', share: 0.06, pct: 57 },
  { name: 'ROCKIES-PRB', share: 0.08, pct: 76 },
];

export interface Kpi {
  id: string;
  label: string;
  value: number;
  unit: Unit;
  /** Change against the previous period, in the KPI's unit. */
  delta: number;
  /** Whether a rise is good (green) or bad (red). */
  goodWhen: 'up' | 'down';
  series: number[];
  href: string;
  sub?: string;
  /** "6 mo": not live in this build. */
  tag?: string;
  illustrated?: boolean;
}

export type AttentionIcon = 'clock' | 'conflict' | 'export' | 'rule' | 'pin' | 'return' | 'shield';
export interface Attention {
  id: string;
  icon: AttentionIcon;
  text: string;
  count: number;
  href: string;
}

export interface FlowLink {
  source: string;
  target: string;
  value: number;
  /** Average days spent on this step. */
  days: number;
}

export interface Activity {
  id: string;
  who: string;
  text: string;
  minutesAgo: number;
  href: string;
  kind: 'approval' | 'verification' | 'sap';
}

export interface Dashboard {
  role: Role;
  scopeLabel: string;
  kpis: Kpi[];
  attention: Attention[];
  areas: { name: string; pct: number }[];
  goal: { months: { label: string; pct: number }[]; monthlyGain: number };
  flow: { links: FlowLink[]; waiting: Record<string, number> };
  quality: {
    heaters: number;
    clean: number;
    severity: { tier: 'High' | 'Medium' | 'Low'; count: number }[];
    topRules: { ruleId: string; name: string; count: number }[];
    lastRun: { minutesAgo: number; ok: boolean; found: number };
  };
  activity: Activity[];
  sap: { approved: number; inFile: number; loaded: number; confirmed: number; batch: number; minutesAgo: number; failed: boolean };
  compliance: { id: string; what: string; where: string; dueDays: number; tag?: string }[];
}

/* ---- helpers --------------------------------------------------------------------------------------------------- */

function seeded(text: string): () => number {
  let a = [...text].reduce((h, c) => Math.imul(h ^ c.charCodeAt(0), 2654435761), 1779033703) >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/** A gentle walk of `n + 1` points that ends exactly at `end` and starts near `end - delta`. */
function walk(rand: () => number, n: number, end: number, delta: number, noise: number): number[] {
  const start = end - delta;
  const pts = Array.from({ length: n + 1 }, (_, i) => start + ((end - start) * i) / n + (rand() - 0.5) * noise);
  pts[n] = end;
  return pts.map((v) => Math.max(0, +v.toFixed(1)));
}

const PERIOD_SCALE: Record<Period, number> = { 7: 0.3, 30: 1, 90: 2.6 };
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/* ---- the dashboard --------------------------------------------------------------------------------------------- */

export function dashboard(role: Role, scope: string, period: Period): Dashboard {
  const area = AREAS.find((a) => a.name === scope);
  const share = area?.share ?? 1;
  const keyPct = area?.pct ?? 58;
  const rand = seeded(`${role}|${scope}|${period}`);
  const n = (v: number) => Math.round(v * share);
  const pScale = PERIOD_SCALE[period];
  const pd = (v: number) => +(v * Math.sqrt(period / 30)).toFixed(1);

  // Open requests today (not period-bound): 8 stage 1, 4 stage 2, 2 returned, 6 awaiting export at "All".
  const stage1 = n(8);
  const stage2 = n(4);
  const returned = n(2);
  const awaitingExport = n(6);
  const clean = Math.round((area ? 0.55 + (area.pct - 38) / 150 : 0.68) * 100);
  const violations = n(15);

  const kpi = (k: Omit<Kpi, 'series'> & { noise?: number }): Kpi => ({ ...k, series: walk(rand, period, k.value, k.delta, k.noise ?? Math.max(1, Math.abs(k.delta) * 0.6)) });

  const waiting = kpi({ id: 'waiting', label: 'Waiting for me', value: stage1 + stage2, unit: 'count', delta: -Math.max(1, n(3)), goodWhen: 'down', href: hrefFor('/approvals'), sub: `${stage1} stage 1 · ${stage2} stage 2`, illustrated: true });
  const cleanK = kpi({ id: 'clean', label: 'Clean heaters', value: clean, unit: '%', delta: pd(5), goodWhen: 'up', href: hrefFor('/equipment', { 'sel.ruleBreaks': 'none', ...(area ? { 'f.profitCenterName': area.name } : {}) }) });
  const keyK = kpi({ id: 'key', label: 'Key fields verified', value: keyPct, unit: '%', delta: pd(4), goodWhen: 'up', href: hrefFor('/equipment', { 'sel.verificationPct': 'low,part', ...(area ? { 'f.profitCenterName': area.name } : {}) }) });
  const violK = kpi({ id: 'violations', label: 'Open violations', value: violations, unit: 'count', delta: -Math.max(1, n(4)), goodWhen: 'down', href: hrefFor('/equipment', { 'sel.ruleBreaks': 'some', ...(area ? { 'f.profitCenterName': area.name } : {}) }) });
  const cycleK = kpi({ id: 'cycle', label: 'Avg cycle time', value: area ? +(4.5 + rand() * 3).toFixed(1) : 5.8, unit: 'days', delta: pd(-0.6), goodWhen: 'down', href: hrefFor('/approvals', { tab: 'APPROVED' }), noise: 0.4 });

  const kpis =
    role === 'field'
      ? [waiting, cleanK, keyK, violK, kpi({ id: 'mine', label: 'Verified by me this month', value: 9, unit: 'count', delta: 3, goodWhen: 'up', href: hrefFor('/field') })]
      : role === 'hse'
        ? [waiting, keyK, violK, kpi({ id: 'psv', label: 'Overdue PSVs', value: n(4) || 1, unit: 'count', delta: -1, goodWhen: 'down', href: hrefFor('/equipment'), tag: '6 mo' }), kpi({ id: 'methane', label: 'Methane inventory gaps', value: n(7) || 2, unit: 'count', delta: 2, goodWhen: 'down', href: hrefFor('/equipment'), tag: '6 mo' })]
        : [waiting, cleanK, keyK, violK, cycleK];

  const attentionAll: Attention[] =
    role === 'field'
      ? [
          { id: 'assigned', icon: 'pin', text: 'heaters assigned to you to verify at Carlsbad Central Battery', count: 5, href: hrefFor('/field') },
          { id: 'returned', icon: 'return', text: 'requests returned to you to correct', count: returned, href: hrefFor('/approvals', { tab: 'RETURNED' }) },
          { id: 'near', icon: 'pin', text: 'unverified heaters within 10 miles', count: 7, href: hrefFor('/equipment', { view: 'map', near: 1 }) },
        ]
      : [
          { id: 'old', icon: 'clock', text: 'requests older than 7 days', count: n(3), href: hrefFor('/approvals') },
          { id: 'conflict', icon: 'conflict', text: 'conflicting requests on SYN-EQ-0018', count: area && area.share < 0.15 ? 0 : 2, href: hrefFor('/equipment/18') },
          { id: 'batch', icon: 'export', text: 'lines failed in EVOLVE batch 10', count: area ? 0 : 2, href: hrefFor('/export') },
          role === 'hse'
            ? { id: 'psv', icon: 'shield', text: 'PSV inspections overdue (6 mo)', count: n(4) || 1, href: hrefFor('/equipment') }
            : { id: 'rule', icon: 'rule', text: 'heaters broke HEATER_DUTY in the last run', count: n(8), href: hrefFor('/rules/HEATER_DUTY') },
        ];

  // 12 months to now (Dec 2026): Sep 2027 at the fleet's current rate; an area runs at its own level.
  const ratio = keyPct / 58;
  const fleet = [21, 23, 25.5, 27.5, 30, 32, 34.5, 36.5, 44.2, 46.8, 49.4, 52].map((v) => +(v * ratio).toFixed(1));
  const goal = { months: fleet.map((pct, i) => ({ label: `${MONTHS[i]} 2026`, pct })), monthlyGain: +(2.6 * ratio * ratio).toFixed(2) };

  // Request flow for the period; what waits at each stage is today's queue.
  const f = (v: number) => Math.max(0, Math.round(v * share * pScale));
  const links: FlowLink[] = [
    { source: 'Field verification', target: 'Responsible', value: f(20), days: 0.4 },
    { source: 'Rule', target: 'Responsible', value: f(13), days: 0.1 },
    { source: 'Manual', target: 'Responsible', value: f(6), days: 0.2 },
    { source: 'Responsible', target: 'Accountable', value: f(27), days: 2.8 },
    { source: 'Responsible', target: 'Returned', value: f(2), days: 3.4 },
    { source: 'Responsible', target: 'Rejected', value: f(2), days: 2.1 },
    { source: 'Accountable', target: 'Approved', value: f(22), days: 1.9 },
    { source: 'Accountable', target: 'Rejected', value: f(1), days: 2.5 },
    { source: 'Approved', target: 'In EVOLVE file', value: f(16), days: 1.2 },
    { source: 'In EVOLVE file', target: 'Confirmed in SAP', value: f(14), days: 0.8 },
  ].filter((l) => l.value > 0);

  const activityAll: (Activity & { area: string })[] = [
    { id: 'a1', who: 'Riley Brooks', text: 'approved CR-000031: heat duty on SYN-EQ-0012', minutesAgo: 6, href: hrefFor('/requests/31'), kind: 'approval', area: 'OP RES DB NM' },
    { id: 'a2', who: 'Sam Lee', text: 'verified 5 key fields on SYN-EQ-0004', minutesAgo: 22, href: hrefFor('/equipment/4'), kind: 'verification', area: 'OP RES MB' },
    { id: 'a3', who: 'SAP loader', text: 'confirmed 9 lines from EVOLVE batch 11', minutesAgo: 48, href: hrefFor('/export'), kind: 'sap', area: '' },
    { id: 'a4', who: 'Casey Morgan', text: 'returned CR-000027: model number needs a photo', minutesAgo: 75, href: hrefFor('/requests/27'), kind: 'approval', area: 'OP RES DB TX' },
    { id: 'a5', who: 'Pat Nguyen', text: 'verified the nameplate of SYN-EQ-0021', minutesAgo: 130, href: hrefFor('/equipment/21'), kind: 'verification', area: 'OP EOR' },
    { id: 'a6', who: 'Jordan Diaz', text: 'approved CR-000024: manufacturer on SYN-EQ-0007', minutesAgo: 190, href: hrefFor('/requests/24'), kind: 'approval', area: 'OP RES DB NM' },
    { id: 'a7', who: 'SAP loader', text: 'rejected 2 lines in EVOLVE batch 10', minutesAgo: 260, href: hrefFor('/export'), kind: 'sap', area: '' },
    { id: 'a8', who: 'Riley Brooks', text: 'verified 3 heaters at Red Mesa CTB', minutesAgo: 420, href: hrefFor('/field'), kind: 'verification', area: 'OP RES DB NM' },
  ];

  const severity = [
    { tier: 'High' as const, count: n(6) },
    { tier: 'Medium' as const, count: n(9) },
    { tier: 'Low' as const, count: 0 },
  ];

  return {
    role,
    scopeLabel: area?.name ?? 'All profit centres',
    kpis,
    attention: attentionAll.filter((a) => a.count > 0).slice(0, 4),
    areas: (area ? AREAS.filter((a) => a.name === area.name) : AREAS).map((a) => ({ name: a.name, pct: a.pct })).sort((a, b) => a.pct - b.pct),
    goal,
    flow: { links, waiting: { Responsible: stage1, Accountable: stage2, Returned: returned, Approved: awaitingExport } },
    quality: {
      heaters: n(60),
      clean: Math.round((n(60) * clean) / 100),
      severity,
      topRules: [
        { ruleId: 'HEATER_DUTY', name: 'Heater heat duty', count: n(8) },
        { ruleId: 'HEATER_CLASS_FIRED', name: 'Heater class is fired', count: n(4) },
        { ruleId: 'ENGINEERING_TAG_UNIQUE', name: 'Engineering tag unique', count: n(3) },
      ],
      lastRun: { minutesAgo: 95, ok: true, found: violations },
    },
    activity: activityAll.filter((a) => !area || !a.area || a.area === area.name),
    sap: { approved: awaitingExport, inFile: n(14), loaded: n(9), confirmed: n(9), batch: 10, minutesAgo: 260, failed: !area },
    compliance: [
      { id: 'c1', what: 'PSV inspection', where: 'SYN-EQ-0012 · Red Mesa CTB', dueDays: 3, tag: '6 mo' },
      { id: 'c2', what: 'Methane inventory reconciliation', where: 'Coyote Draw Pad', dueDays: 6, tag: '6 mo' },
      { id: 'c3', what: 'Burner management system test', where: 'SYN-EQ-0021 · Salt Flat Battery', dueDays: 11 },
      { id: 'c4', what: 'Hot work permit renewal', where: 'Sandhill CTB', dueDays: 15 },
      { id: 'c5', what: 'PSV inspection', where: 'SYN-EQ-0004 · Juniper Pad', dueDays: 22, tag: '6 mo' },
      { id: 'c6', what: 'Annual emissions survey', where: 'Mustang Tank Battery', dueDays: 28 },
    ],
  };
}

/** Months from Jan 2027 on, for the projection. */
export const futureMonth = (i: number) => `${MONTHS[i % 12]} ${2027 + Math.floor(i / 12)}`;
